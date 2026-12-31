import SwiftUI

// What the search in the settings can lead to. How it finds things and gets there is in Parts/PartNav.swift.

extension AppSettings {
    /// Everything there is on this device right now. Made anew for each search: what's there depends on the settings themselves, the servers and the shelves.
    /// The titles are the ones on the pages, the other words are in English and German. The test step "findall" opens every one of them and says which ones don't arrive.
    static var entries: [PartEntry] {
        let defaults = UserDefaults.standard, store = LibraryStore.shared
        var all: [PartEntry] = []
        typealias Needed = (title: LocalizedStringResource, spot: String, isOn: Bool)

        func page(_ title: LocalizedStringResource, _ page: String, _ also: String) { all.append(PartEntry(title, page: page, also: also)) }
        /// `needs`: what has to be on for it to show, from the outside in.
        func add(_ page: String, _ section: LocalizedStringResource?, _ title: LocalizedStringResource, _ spot: String, _ also: String, needs: [Needed] = [], sheet: (@MainActor () -> Void)? = nil) {
            all.append(PartEntry(title, page: page, section: section, also: also, spot: spot, needs: needs.first { !$0.isOn }.map { ($0.title, $0.spot) }, sheet: sheet))
        }

        page("General", "general", "app, basics, start, preferences, options, other, Grundlagen, Allgemeines")
        add("general", nil, "Haptic Feedback", "Haptic Feedback", "vibration, vibrate, taptic, trackpad, buzz, Vibrieren, Rückmeldung")
        #if os(macOS)
        let inMenuBar: Needed = ("Player in the Menu Bar", "Player in the Menu Bar", MenuBarPlayer.shared.isOn)
        add("general", nil, "Player in the Menu Bar", "Player in the Menu Bar", "mini player, small player, status bar, menubar, top of the screen, tray, icon, controls, Menüleiste, kleiner Player")
        add("general", nil, "Song Title Beside It", "Song Title Beside It", "menu bar, song name, title, text, width, Menüleiste, Songtitel", needs: [inMenuBar])
        #endif
        add("general", nil, "Look for Notices", "Look for Notices", "news, announcements, updates, new version, messages, nsbmedia, check automatically, privacy, connection, Neuigkeiten, Mitteilungen, Aktualisierung, Datenschutz")
        add("general", nil, "Show Welcome Again", "welcome", "welcome screen, introduction, intro, tour, first start, onboarding, Willkommen, Einführung, Begrüssung")

        page("Servers", "library", "plex, jellyfin, account, login, log in, sign in, password, media server, libraries, music folder, source, connect, navidrome, subsonic, Konto, Anmeldung, anmelden, Passwort, Mediathek, Bibliothek, Quelle, verbinden")
        if store.plexUsers.count > 1 { for user in store.plexUsers { add("library", "Plex User", .ready(user.name), "user/" + user.id, "switch user, change user, profile, person, plex home, family, who is listening, Benutzer wechseln, Profil, Familie") } }
        for server in store.servers {
            for library in store.libraries[server.id] ?? [] { add("library", .ready(server.name), .ready(library.title), "library/" + server.id + "/" + library.id, "library, show library, hide library, music library, Mediathek, Bibliothek") }
            if server.kind == .jellyfin { add("library", .ready(server.name), "Sign Out of This Server", "signout/" + server.id, "log out, logout, disconnect, remove server, jellyfin, abmelden, Server entfernen, trennen") }
        }
        if store.hasPlex { add("library", nil, "Sign Out of Plex", "Sign Out of Plex", "log out, logout, disconnect, remove account, abmelden, Konto entfernen, trennen") }
        else { add("library", nil, "Sign In with Plex", "Sign In with Plex", "log in, login, connect, plex account, anmelden, verbinden, Konto") }
        add("library", nil, "Add Jellyfin Server", "Add Jellyfin Server", "connect server, new server, another server, address, log in, emby, Server hinzufügen, neuer Server, Adresse, anmelden")
        add("library", nil, "Reload Library", "Reload Library", "refresh, rescan, scan, update, sync, missing albums, new music not showing, new songs, neu laden, aktualisieren, fehlende Alben, neue Musik")

        add("library", "Your Devices", "Sync Settings and Folders", "Sync Settings and Folders", "same on all your devices, sync, synchronise, synchronize, cloud, icloud, playlist folders, pins, transfer settings, iphone, mac, auf allen Geräten gleich, synchronisieren, abgleichen, Playlist-Ordner, Einstellungen übertragen")
        add("library", "Your Devices", "What’s Synced", "What’s Synced", "what's the same, which settings are synced, sync list, per device, was ist gleich, welche Einstellungen, pro Gerät")

        #if !STORE
        let lidarr = Lidarr.shared
        page("Requests", "requests", "lidarr, ask for music, wish, order music, missing albums, get new music, discover, overseerr, connect lidarr, Wünsche, Musik anfragen, fehlende Alben, entdecken" + (lidarr.isOn ? "" : ", api key, address, Adresse, Schlüssel"))
        let forToken = "cloudflare, service token, access token"
        if !lidarr.isOn {
            add("requests", "Connect Lidarr", "Address", "Address", "lidarr server, url, host, port, 8686, link, connect, verbinden")
            add("requests", "Connect Lidarr", "API Key", "API Key", "lidarr key, token, password, link, connect, Schlüssel, verbinden")
        } else if lidarr.state == .needsSignIn {
            add("requests", "Lidarr", "Sign In with Browser", "Sign In with Browser", "cloudflare, access, log in, login, anmelden")
            add("requests", "Lidarr", "Client ID", "Client ID", forToken)
            add("requests", "Lidarr", "Client Secret", "Client Secret", forToken)
            add("requests", "Lidarr", "Disconnect Lidarr", "Disconnect", "remove lidarr, unlink, sign out, log out, entfernen, abmelden")
        } else {
            add("requests", "Lidarr", "Address", "Address", "lidarr server, url, host, port")
            add("requests", "Lidarr", "Status", "Status", "lidarr version, connected, connection, is it working, verbunden, Verbindung")
            if !lidarr.folders.isEmpty {
                add("requests", "New Requests", "Music Folder", "Music Folder", "root folder, where downloads go, path, destination, Zielordner, Pfad")
                add("requests", "New Requests", "Quality", "requests/Quality", "quality profile, flac, mp3, lossless, request quality, Qualitätsprofil, verlustfrei")
                add("requests", "New Requests", "Releases", "Releases", "metadata profile, singles, eps, live albums, compilations, Metadatenprofil, Livealben")
            }
            add("requests", "Lidarr", "Check Connection", "Check Again", "test connection, refresh, retry, reconnect, Verbindung testen, neu verbinden")
            add("requests", "Lidarr", "Disconnect Lidarr", "Disconnect", "remove lidarr, unlink, sign out, log out, entfernen, abmelden")
        }
        #endif

        page("Export & Import", "transfer", "backup, move, transfer, migrate, save library, restore, other server, new server, m3u, csv, file, share playlist, Sicherung, umziehen, übertragen, wiederherstellen, Datei, Playlist teilen")
        add("transfer", nil, "Whole Library", "Export Library", "export, backup, save everything, playlists, collections, ratings, zip, exportieren, sichern, alles speichern")
        add("transfer", nil, "From a File", "Import", "import, restore, load playlist, m3u, m3u8, csv, xspf, spotify, apple music, itunes, xml, importieren, wiederherstellen, Playlist laden")
        add("transfer", nil, "Missing Songs", "Missing Songs", "not in library, not found, request, wanted, import, fehlende Titel, nicht gefunden, anfragen")

        let autoplay: Needed = ("Autoplay", "Autoplay", Player.shared.autoplay)
        page("Playback", "playback", "player, play, music, listening, controls, abspielen, Musik, hören, Steuerung")
        add("playback", nil, "Between Songs", "Between Songs", "transition, gapless, automix, mix, fade, crossfade, silence, gap, pause between songs, dj, blend, Übergang, lückenlos, überblenden, Stille, Lücke")
        add("playback", nil, "Crossfade", "Crossfade", "fade length, crossfade duration, seconds, overlap, Dauer, Sekunden, überblenden", needs: [("Between Songs", "Between Songs", defaults.string(forKey: "transition") == Transition.crossfade.rawValue)])
        add("playback", nil, "Even Out Volume", "Even Out Volume", "loudness, normalize, normalise, normalization, replaygain, sound check, volume leveling, levelling, too quiet, too loud, same volume, limiter, Lautstärke, normalisieren, zu leise, zu laut, gleich laut")
        add("playback", nil, "Mono", "Mono", "mono audio, one ear, single earbud, stereo, both channels, accessibility, hearing, ein Ohr, ein Kopfhörer, beide Kanäle, Bedienungshilfen, Gehör")
        add("playback", nil, "Autoplay", "Autoplay", "keep playing, continue playing, radio, similar music, infinite, endless, auto play, when the queue ends, recommendations, sonic, weiterspielen, ähnliche Musik, endlos, Empfehlungen, Warteschlange zu Ende")
        add("playback", nil, "After an Album", "After an Album", "next album, what plays after an album, same artist, artist radio, continue with, nächstes Album, gleicher Künstler", needs: [autoplay])
        add("playback", nil, "Add Similar Music As", "Add Similar Music As", "single songs, entire albums, whole albums, similar, einzelne Titel, ganze Alben, ähnliche Musik", needs: [autoplay])
        add("playback", nil, "Add to Recently Played", "Add to Recently Played", "autoplay in history, scrobble, scrobbling, count plays, play count, private, Verlauf, zählen", needs: [autoplay])
        add("playback", nil, "Suggestions Below Playlists", "Suggestions Below Playlists", "suggest songs, suggested songs, recommendations, similar songs, playlist, Vorschläge, Empfehlungen, ähnliche Titel, Playlist")
        add("playback", nil, "Skip Back Button", "Skip Back Button", "rewind, jump back, seconds, 10 seconds, 15 seconds, 30 seconds, podcast, audiobook, zurückspulen, zurückspringen, Sekunden, Hörbuch")
        add("playback", nil, "Skip Ahead Button", "Skip Ahead Button", "fast forward, jump forward, skip forward, seconds, 10 seconds, 15 seconds, 30 seconds, podcast, audiobook, vorspulen, vorspringen, Sekunden, Hörbuch")
        if Platform.isTouch, Rating.isOn {
            add("playback", nil, store.onlyHearts ? "Heart on Lock Screen" : "Star on Lock Screen", "Star on Lock Screen", "favorite, favourite, like, heart, love, rating, control center, now playing, repeat, shuffle, lockscreen, Favorit, Herz, Bewertung, Sperrbildschirm, Kontrollzentrum, wiederholen, zufällig")
        }
        add("playback", nil, "Pressing the Playing Song", "Pressing the Playing Song", "tap song again, click song again, double tap, start over, restart, open player, nochmal tippen, nochmal klicken, von vorne, Player öffnen")
        add("playback", "History", "Clear Automatically", "Clear Automatically", "delete history, keep history, how long, days, weeks, months, recently played, Verlauf löschen, aufbewahren, Tage, Wochen, Monate")
        add("playback", "History", "Plays From Other Devices", "Plays From Other Devices", "sync history, other apps, plexamp, phone, computer, everywhere, scrobble, andere Apps, Handy, überall, abgleichen")
        add("playback", "History", "Clear Now", "Clear Now", "delete history, clear history, erase, remove recently played, forget, privacy, Verlauf löschen, vergessen, Datenschutz")

        let eq = Equalizer.shared
        let sounds = (Equalizer.sounds + Equalizer.devices + [Equalizer.flat]).map(\.title).joined(separator: ", ")
        page("Equalizer", "equalizer", "eq, equaliser, sound, bass, treble, tone, frequencies, bands, Klang, Höhen, Tiefen, Frequenzen")
        add("equalizer", nil, "Equalizer", "Equalizer", "eq, turn on equalizer, sound, bass, treble, tone, Klang, Höhen, einschalten")
        add("equalizer", nil, "Preset", "Preset", "sound profile, bass boost, headphones, speakers, airpods, earbuds, rock, pop, Klangprofil, Kopfhörer, Lautsprecher, \(sounds)")
        if eq.current == nil { add("equalizer", nil, "Save as Preset…", "Preset", "own preset, custom preset, new preset, keep sound, eigene Voreinstellung, Klang speichern") }
        add("equalizer", nil, "Reset All", "Reset All", "reset equalizer, flat, bands, back to normal, neutral, default, frequencies, hz, zurücksetzen, normal, Standard, Frequenzen")
        for preset in eq.own { add("equalizer", "Saved Presets", .ready(preset.name), "preset/" + preset.id, "own preset, custom preset, eigene Voreinstellung") }

        page("Quality", "quality", "bitrate, kbps, streaming, lossless, hi-res, high resolution, flac, mp3, opus, transcode, transcoding, convert, audio quality, sound quality, verlustfrei, Klangqualität, umwandeln, Tonqualität")
        add("quality", "Streaming", Platform.onUsualNet, "streaming/usual", "wifi, wlan, home network, ethernet, streaming quality, bitrate, lossless, original, flac, sound quality, Heimnetz, Qualität, verlustfrei")
        add("quality", "Streaming", Platform.onMobileNet, "streaming/mobile", "cellular, mobile data, 5g, lte, hotspot, tethering, save data, data usage, streaming quality, bitrate, mobile Daten, Datenverbrauch, unterwegs, Daten sparen")
        add("quality", nil, "Load Ahead", "Load Ahead", "preload, buffer, buffering, cache next songs, prefetch, stutters, interruptions, tunnel, Puffer, puffern, nächste Titel, Aussetzer, Unterbrüche")
        add("quality", nil, Platform.alsoOnMobileNet, "preload/mobile", "load ahead on cellular, preload on mobile data, 5g, lte, hotspot, data usage, mobile Daten, Datenverbrauch, unterwegs")

        #if os(iOS)
        if WatchLink.shared.isThere { page("Apple Watch", "watch", "watch, wrist, watchOS, download to watch, Uhr, Handgelenk, Musik auf der Uhr") }
        #endif
        page("Downloads", "downloads", "offline, save, storage, space, travel, flight, cache, herunterladen, Speicher, Platz, Reise, Flug, unterwegs")
        add("downloads", nil, "Storage", "Storage", "free space, disk space, used space, how much space, size, room, full, freier Platz, Speicherplatz, belegt, voll, Grösse")
        add("downloads", nil, "Manage Downloads", "Manage Downloads", "remove downloads, delete downloads, downloaded music, list, free up space, clear downloads, Downloads löschen, geladene Musik, Platz schaffen, Liste")
        add("downloads", nil, "Quality", "downloads/Quality", "download quality, smaller files, file size, bitrate, original, flac, mp3, convert, kleinere Dateien, Dateigrösse, umwandeln")
        add("downloads", nil, "Download Over", "Download Over", "wifi only, mobile data, cellular, 5g, lte, hotspot, data usage, nur WLAN, mobile Daten, Datenverbrauch")
        add("downloads", nil, "Offline Mode", "Offline Mode", "airplane mode, aeroplane, flight mode, no internet, plane, without server, only downloads, Flugmodus, ohne Internet, ohne Server, nur Downloads")
        add("downloads", nil, "Keep Played Songs", "Keep Played Songs", "cache, cache size, storage limit, gigabytes, gb, temporary files, maximum space, Zwischenspeicher, Gigabyte, Höchstmenge")
        add("downloads", nil, "Used", "Used", "clear cache, empty cache, delete cache, clear played songs, cache size, free up space, Zwischenspeicher leeren, Cache löschen, Platz schaffen")

        page("Appearance", "appearance", "theme, design, look, colours, colors, dark mode, Aussehen, Farben, Dunkelmodus")
        add("appearance", nil, "Look", "Look", "dark mode, light mode, theme, night, system, bright, black, white, appearance, Dunkelmodus, dunkel, hell, Nacht, schwarz, weiss")
        add("appearance", nil, "Accent Color", "Accent Color", "colour, tint, highlight color, theme, red, orange, yellow, green, blue, purple, pink, Farbe, rot, gelb, grün, blau, violett, rosa")
        if Platform.isTouch { add("appearance", nil, "Keep Screen On in Player", "Keep Screen On in Player", "auto lock, autolock, sleep, stay awake, screen timeout, display off, always on, dim, lyrics, Bildschirm an, automatische Sperre, wach bleiben, dunkel, Songtext") }

        page("Pages", "pages", "covers, artwork, home, album page, artist page, what is shown, details, layout, Cover, Startseite, Albumseite, Künstlerseite, was gezeigt wird")
        add("pages", nil, "Cover Size", "Cover Size", "artwork size, album art, bigger covers, smaller covers, grid, columns, zoom, thumbnails, grössere Cover, kleinere Cover, Raster, Spalten")
        add("pages", nil, store.onlyHearts ? "Favorites" : "Ratings", "Ratings", "stars, star ratings, hearts, rate, rating, like, love, favourite, favorites, hide stars, rated, Sterne, Herzen, bewerten, Favoriten, Sterne ausblenden")
        add("pages", "Show", "Release Year of Albums", "Release Year of Albums", "year under covers, date, album year, Jahr, Erscheinungsjahr, Datum")
        add("pages", "Show", "Play Counts", "Play Counts", "how often played, number of plays, times played, statistics, plays, wie oft gehört, Anzahl, Statistik")
        add("pages", "Show", "Download Marks on Songs", "Download Marks on Songs", "downloaded sign, download icon, arrow, badge, symbol, geladen, Pfeil, Zeichen")
        add("pages", "Show", "Top Songs on Artist Pages", "Top Songs on Artist Pages", "popular songs, most played, best songs, hits, artist page, beliebte Titel, meistgehört, beste Songs, Künstlerseite")
        add("pages", nil, "Shelves on Home", "Shelves on Home", "customise home, customize home, home screen, start page, front page, rows, sections, move shelves, sort shelves, hide shelves, Startseite anpassen, Reihen, Abschnitte, Regale sortieren, verschieben, ausblenden")
        let layout = HomeLayout.shared, open: @MainActor () -> Void = { layout.editsFromSettings = true }
        for shelf in layout.shelves { add("pages", "Shelves on Home", .ready(shelf.title), "shelf/" + shelf.id.uuidString, "shelf, row, move, order, remove, Regal, Reihe, verschieben, entfernen", sheet: open) }
        add("pages", "Shelves on Home", "Add Shelf…", "Add Shelf…", "new shelf, own shelf, custom row, genre shelf, playlist on home, artist on home, neues Regal, eigene Reihe", sheet: open)
        add("pages", "Shelves on Home", "Back to Standard…", "home/Back to Standard…", "reset home, default shelves, restore home, Startseite zurücksetzen, wiederherstellen", sheet: open)
        if let shelf = layout.shelves.first {
            let edit: @MainActor () -> Void = { layout.edited = shelf.id; layout.editsFromSettings = true }, title = LocalizedStringResource.ready(shelf.title)
            if shelf.content != .playlists { add("pages", title, "From", "From", "source of a shelf, genre, collection, library, artist, playlist, Quelle, Sammlung, Künstler", sheet: edit) }
            add("pages", title, "Show As", "Show As", "shelf look, row, grid, list, cards, big covers, layout, Darstellung, Reihe, Raster, Liste, Karten", sheet: edit)
            add("pages", title, "Show at Most", "Show at Most", "limit, number, how many on a shelf, maximum, shelf length, Anzahl, wie viele, Höchstzahl", sheet: edit)
            add("pages", title, "Order", "Order", "sort, sorting, newest, rating, random, most played, recently added, sortieren, Sortierung, neueste, zufällig, meistgehört", sheet: edit)
            add("pages", title, "Name", "Name", "rename shelf, shelf title, own name, umbenennen, Titel", sheet: edit)
        }

        #if os(macOS)
        page("Sidebar", "sidebar", "menu, navigation, left side, hide entries, customise, customize, move entries, Menü, links, Einträge ausblenden, anpassen, verschieben")
        for part in SidebarLayout.Part.allCases { for entry in SidebarLayout.shared.everything(part) { add("sidebar", .ready(part.title), .ready(entry.title), "side/" + entry.id, "sidebar entry, hide, show, Eintrag, ausblenden, einblenden") } }
        add("sidebar", nil, "Back to Standard…", "sidebar/Back to Standard…", "reset sidebar, default sidebar, restore sidebar, Seitenleiste zurücksetzen, wiederherstellen")
        #endif

        page("Lyrics", "lyrics", "words, text, songtext, lrclib, netease, synced lyrics, sing along, Liedtext, Texte, mitsingen")
        add("lyrics", nil, "Highlight", "Highlight", "word by word, line by line, by word, by line, synced, not synced, sync, plain lyrics, timing, Wort für Wort, Zeile für Zeile, synchron")
        add("lyrics", nil, "Display", "Display", "scroll, scrolling, karaoke look, lyrics style, lyrics layout, Darstellung, Stil")
        add("lyrics", nil, "Alignment", "Alignment", "centered, centred, center, left, align, middle, zentriert, Mitte, links, ausrichten")
        add("lyrics", nil, "Text Size", "Text Size", "font size, bigger lyrics, larger text, smaller text, lyrics size, small text, Schriftgrösse, grössere Schrift, kleinere Schrift")
        add("lyrics", nil, "Look Up Lyrics Online", "Look Up Lyrics Online", "lrclib, netease, internet, privacy, search lyrics, no lyrics, missing lyrics, Datenschutz, Texte suchen, kein Songtext, fehlender Songtext")

        let model = KaraokeModel.shared.state, isReady = model == .ready
        if model != .unsupported {
            page("Karaoke", "karaoke", "remove vocals, instrumental, sing, singing, voice, vocal remover, backing track, stems, Gesang entfernen, Stimme, singen, Playback")
            let ready: Needed = ("Karaoke Model", "Download Karaoke", isReady)
            if !isReady { add("karaoke", nil, "Karaoke Model", "Download Karaoke", "get karaoke, install, download karaoke, remove vocals, turn on karaoke, Karaoke laden, einrichten, Gesang entfernen") }
            add("karaoke", nil, "Prepare Ahead", "Prepare Ahead", "prepare next songs, separate ahead, how many songs, waiting, im Voraus, wie viele Titel, warten", needs: [ready])
            add("karaoke", nil, "When", "When", "prepare always, only while karaoke is on, energy, battery, immer vorbereiten, Energie, Akku", needs: [ready, ("Prepare Ahead", "Prepare Ahead", (defaults.object(forKey: "karaokeAhead") as? Int ?? 1) > 0)])
            add("karaoke", nil, "Finished Songs", "Finished Songs", "clear finished songs, karaoke cache, karaoke storage, space, delete, Speicher, löschen", needs: [ready])
            if isReady { add("karaoke", nil, "Karaoke Model", "Model", "delete karaoke, remove karaoke, model size, karaoke storage, Karaoke löschen, entfernen, Speicher") }
        }

        page("About", "about", "version, app info, \(AppInfo.version), Info")
        add("about", nil, "What’s New", "news", "changelog, update, updates, news, Neuigkeiten, Änderungen, Aktualisierung")
        page("All Release Notes", "about/releases", "changelog, history, older versions, versions, Versionen, Änderungen, Versionsverlauf")
        page("Privacy", "about/privacy", "privacy policy, data, tracking, Datenschutzerklärung, Daten")
        page("Acknowledgements", "about/credits", "licenses, licences, open source, ffmpeg, credits, Lizenzen, Danksagung")
        add("about", nil, "Help and Feedback", "support", "help, support, contact, report a bug, problem, github, Hilfe, Kontakt, Fehler melden")
        add("about", nil, "Source Code", "source", "github, open source, code, Quelltext")
        #if os(macOS)
        add("about", nil, "Quit \(AppInfo.name)", "quit", "close, exit, stop, beenden, schliessen")
        #endif
        return all
    }
}

// For tests.
extension AppSettings {
    /// The best five for each of the searches ("sound_quality,wifi"), with their scores.
    static func ranking(_ list: String) -> String {
        list.split(separator: ",").map { one in
            let text = one.replacingOccurrences(of: "_", with: " "), hits = PartHit.find(text, in: entries)
            return "\(text) (\(hits.count))\n" + hits.prefix(5).map { "    \(String(format: "%.1f", $0.score)) \($0.entry.title) | \($0.entry.page) | \($0.because ?? "")\($0.entry.needs.map { " | needs \($0.title)" } ?? "")" }.joined(separator: "\n")
        }.joined(separator: "\n")
    }
    /// Opens everything there is, with the settings showing, and tells what isn't there. Sheets are closed again.
    static func openAll(_ part: String?) async -> String {
        var missing: [String] = []
        let all = entries.filter { $0.spot != nil && (part == nil || $0.page.hasPrefix(part!)) }
        for one in all {
            // As by hand: back to the list first.
            if Platform.isTouch { nav.path = []; try? await Task.sleep(for: .seconds(0.65)) }
            nav.open(one)
            let spot = one.needs?.spot ?? one.spot!, inSheet = one.sheet != nil && one.needs == nil
            var isThere = false
            for _ in 0..<(inSheet || Platform.isTouch ? 60 : 24) where !isThere { try? await Task.sleep(for: .milliseconds(50)); isThere = nav.sees(spot) && nav.lit == spot }
            if !isThere { missing.append("\(one.page) \(spot)\(nav.sees(spot) ? " (not lit)" : "")") }
            if inSheet { try? await Task.sleep(for: .milliseconds(150)); HomeLayout.shared.editsFromSettings = false; try? await Task.sleep(for: .milliseconds(Platform.isTouch ? 800 : 500)) }
        }
        return "FINDALL \(all.count) looked up, \(all.filter { $0.needs != nil }.count) lead to another one, \(missing.count) not reached \(missing)"
    }
}
