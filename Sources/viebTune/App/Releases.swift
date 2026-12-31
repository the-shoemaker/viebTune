import Foundation

/// Every version with what it brought, newest first. The first entry is the app's version: the build scripts read it from here.
struct Release: Identifiable {
    struct Group: Identifiable { let kind: Kind; let notes: [String]; var id: String { kind.title } }
    enum Kind {
        case new, better, fixed
        var title: String { switch self { case .new: "New"; case .better: "Better"; case .fixed: "Fixed" } }
        var symbol: String { switch self { case .new: "sparkles"; case .better: "wand.and.rays"; case .fixed: "checkmark.circle" } }
    }
    let version: String
    /// Year, month, day.
    let day: (Int, Int, Int)
    /// Hour and minute, where it was installed first.
    let time: (Int, Int)
    let headline: String
    let groups: [Group]
    var id: String { version }

    static var latest: Release { all[0] }

    /// A headline or note in the reader's language. Only the newer versions have German ones, in Releases.strings.
    static func told(_ text: String) -> String { Bundle.main.localizedString(forKey: text, value: text, table: "Releases") }

    #if STORE
    /// Without what the App Store's version doesn't have.
    static let all: [Release] = every.compactMap { release in
        let groups = release.groups.map { Group(kind: $0.kind, notes: $0.notes.filter { note in !["Lidarr", "equest", "NetEase"].contains { note.contains($0) } }) }.filter { !$0.notes.isEmpty }
        return groups.isEmpty && release.version != every[0].version ? nil : Release(version: release.version, day: release.day, time: release.time, headline: release.headline.contains("equest") ? "Improvements" : release.headline, groups: groups)
    }
    #else
    static var all: [Release] { every }
    #endif

    private static let every = [
        Release(version: "1.15.0", day: (2026, 12, 31), time: (1, 44), headline: "The same on all your devices", groups: [
            .init(kind: .new, notes: [
                "Your settings on all your devices: turn on Sync Settings and Folders in the settings under Servers, on each device. Playlist folders, pins, Home, sidebar, saved filters, smart playlists, accent color, playback and lyrics are the same everywhere then, a few seconds after you change them.",
                "All of it is kept on your own Plex or Jellyfin server and nowhere else. It works for as many devices as you like, also without a connection: what you change on the way arrives later. What fits a device rather than you stays on each one, for example light or dark, sizes and downloads.",
                "The menus Add to Playlist and Add to Collection show a check mark where an album, artist or song is already in. A dash means that only a part of it is.",
                "Hold an album, a playlist or a song on the watch, and a menu opens: play it next, add it to the queue or to a playlist, rate it, download it, or go to its album or artist. In the queue, you remove songs the same way.",
            ]),
            .init(kind: .better, notes: [
                "Nothing lands in a playlist twice by accident: viebTune says that it’s already in there, and Add Again does it anyway. If only some of the songs are new, those are added.",
                "Messages on the Mac appear over the middle of the player, also with the sidebar and the queue open. They used to be in the middle of the window.",
                "When you open a pinned album on Home, its cover keeps its round corners and its shadow on the way to the page and back.",
                "The watch app is more colorful. The first page shows what’s playing and your covers, albums, artists and playlists lie on their own picture, and lists have a color each.",
                "Tap the cover in the player on the watch, and only the cover, the title and one button stay. The volume is a slim bar now, and the screen dims without a jump.",
            ]),
            .init(kind: .fixed, notes: [
                "The watch only found lyrics that are on your server. Now it looks for them the way your iPhone does.",
                "Removing the last download on the watch could close the app.",
            ]),
        ]),
        Release(version: "1.14.0", day: (2026, 12, 30), time: (22, 10), headline: "viebTune on your wrist", groups: [
            .init(kind: .new, notes: [
                "An app for Apple Watch, for watchOS 26 and newer. It plays from your server or from its own downloads and needs no iPhone nearby. Open it once with your iPhone around, and it knows your servers, libraries and pins.",
                "Download albums, playlists, artists and songs to the watch, as many as fit. You choose them on the watch or on the iPhone, in the menu of every album. Its storage page shows what takes up how much room, and a swipe removes it.",
                "The player on the watch has the cover on the whole screen, the volume on the Digital Crown, lyrics that move along, the queue, rating, shuffle, repeat and the sleep timer. Press the time line, and the crown moves through the song.",
                "With an Apple Watch, the iPhone’s settings show what’s on it and how much room is left, and you can remove things from there.",
            ]),
            .init(kind: .fixed, notes: [
                "Downloads in a smaller quality stayed as big as the original. They’re made smaller again.",
                "Covers of downloaded music could be missing without a connection if you closed the app right after downloading. They’re fetched the next time you open it.",
            ]),
        ]),
        Release(version: "1.13.0", day: (2026, 12, 30), time: (21, 10), headline: "Widgets", groups: [
            .init(kind: .new, notes: [
                "Now Playing as a widget, on iPhone, iPad and Mac: cover, title and time, with buttons that work right there. The large size also shows the next songs or your pinned music, and a press plays them.",
                "Your Music shows covers from your library: recently played or added, pinned, most played, playlists, or what you choose yourself. A press plays an album without opening viebTune.",
                "One Press is a widget for a single album, artist, playlist, collection or song.",
                "Set up every widget by editing it: its look, an extra button such as Favorite, Shuffle or Speaker, and what a press opens. The speaker button leads right to where you choose it.",
                "On iPhone, there are small ones for the Lock Screen, and buttons for Control Center: play or pause, favorite the song, or play music you’ve chosen.",
            ]),
        ]),
        Release(version: "1.12.0", day: (2026, 12, 30), time: (20, 15), headline: "Siri and Shortcuts", groups: [
            .init(kind: .new, notes: [
                "Ask Siri for music from your library, for example “Play Late Nights in viebTune”: an album, an artist, a playlist, a collection or a song. It also finds names that are heard a little wrong.",
                "In the Shortcuts app, viebTune can play music, add it to the queue, shuffle your library, go on where you stopped, start a radio, set the sleep timer, favorite the song and tell you what’s playing. Use it in an automation, for example a playlist that starts in your car.",
            ]),
        ]),
        Release(version: "1.11.0", day: (2026, 12, 30), time: (19, 51), headline: "Take your library with you", groups: [
            .init(kind: .new, notes: [
                "Export your whole library into one file: playlists, collections, ratings, folders, sidebar, Home and settings. Import it in a library with the same music, on this server or another one, and it looks the same there.",
                "Export a single playlist from its menu: for viebTune, as M3U for nearly every music player, or as a table (CSV).",
                "Import playlists from other apps: M3U, CSV, XSPF and the XML file of Apple Music. viebTune finds the songs in your library, even if they’re written a little differently.",
                "Songs that are missing after an import are on a list in the settings, with their covers. Once one is in your library, it goes to its place in the playlist by itself.",
                "Connected to Lidarr, you can request the missing ones there, one album or all at once.",
                "Choose the speaker on the Mac: press the volume button. Only viebTune’s sound goes there, the rest of the Mac stays where it is. If your headphones disconnect, the music stops instead of playing out loud.",
                "Pin albums, artists, songs, playlists and collections to Home on iPhone. They’re on a shelf at the top, and you can sort them by pressing its heading.",
            ]),
        ]),
        Release(version: "1.10.0", day: (2026, 12, 30), time: (18, 50), headline: "Playlists, your way", groups: [
            .init(kind: .new, notes: [
                "Smart playlists fill themselves by your rules, for example “rock from the nineties, not played in a year, 50 songs at most”. You see right away which songs fit, and you can change the rules later. On Plex, the server keeps them up to date itself.",
                "Turn any filter or search into a playlist: either with the songs that are there now, or as a smart one that keeps up.",
                "Folders for playlists, on their page and in the sidebar of the Mac, where you drag them in and out. They’re only on this device, as servers don’t have folders.",
                "Suggestions below a playlist, in a box of their own, with a button for others. If you don’t want them, switch them off right there or in the settings under Playback.",
                "Playlists and collections have a description, and your own picture can be moved and zoomed until it fits. Drop one on it, paste it, or choose it from your photos.",
                "In the menu of a playlist under Organize: duplicate, merge with others, find doubles, and a smooth order. For that, viebTune listens to a bit of every song and puts those that go well together next to each other.",
            ]),
            .init(kind: .better, notes: [
                "Drag songs to another place right on the page of a playlist, several at once too, and albums on the page of a collection. Playlists and collections each remember how you sorted them.",
            ]),
        ]),
        Release(version: "1.9.4", day: (2026, 12, 30), time: (17, 22), headline: "Fine-tuned lyrics", groups: [
            .init(kind: .better, notes: [
                "The options for the lyrics are a small panel now that stays open while you change things. The timing is in one line: minus, plus, and a press on the number takes it back. Hold a button to go faster.",
                "The buttons at the top right of the Mac’s window keep their size and place when the lyrics or the queue move between the side and the big player.",
            ]),
            .init(kind: .fixed, notes: [
                "The cover in the big player on the Mac could be missing.",
                "The karaoke panel on iPhone is readable over every cover.",
            ]),
        ]),
        Release(version: "1.9.3", day: (2026, 12, 30), time: (14, 33), headline: "Smoother pages", groups: [
            .init(kind: .better, notes: [
                "Pages open more smoothly on the Mac, and scrolling is smooth right away. Until now, the app stayed busy with the movement for another half second after it looked finished.",
                "Chosen songs that stand next to each other on the Mac are one smooth block now, instead of a stack of separate boxes.",
            ]),
        ]),
        Release(version: "1.9.2", day: (2026, 12, 30), time: (13, 26), headline: "Straight to the song", groups: [
            .init(kind: .better, notes: [
                "Going to the album of a song now leads to the song itself: it moves softly to the middle and lights up for a moment.",
                "Choosing several songs on the Mac with ⌘ or ⇧ now leads straight into Select: the numbers fade into check marks, and a click is enough for each further song. Escape ends it.",
                "What you’ve pinned to the sidebar says below its name whether it’s an album, an artist, a song or a collection.",
            ]),
        ]),
        Release(version: "1.9.1", day: (2026, 12, 30), time: (12, 17), headline: "Both ways", groups: [
            .init(kind: .better, notes: [
                "While you choose songs on the Mac, a click with ⇧ also takes out: click one song, then another chosen one with ⇧, and everything between them is out again. If the second one wasn’t chosen, they’re all added.",
            ]),
        ]),
        Release(version: "1.9.0", day: (2026, 12, 30), time: (11, 45), headline: "Closer at hand", groups: [
            .init(kind: .new, notes: [
                "Songs can be pinned to the sidebar too, on the Mac and the iPad. Press one there and it plays. On the iPad, its album opens too.",
                "Select is in the menu of every song on the Mac as well. After that, a click is enough for each further song.",
                "⌘1 to ⌘9 lead to the first entries of the sidebar, in the order you gave them.",
                "⇧⌘F searches your whole library from anywhere. ⌘F looks on the page you’re on, and everywhere if that page has no search of its own. The full player is now on ⌥⌘F.",
            ]),
            .init(kind: .better, notes: [
                "What you find with the search in the settings opens right at its row, without jumping there afterwards. The row lights up once the page stands still.",
            ]),
            .init(kind: .fixed, notes: [
                "Clicking a song on the Mac no longer pushes down what comes below the list.",
            ]),
        ]),
        Release(version: "1.8.0", day: (2026, 12, 30), time: (1, 53), headline: "Know your songs", groups: [
            .init(kind: .new, notes: [
                "A player in the menu bar of the Mac, with the cover, the timeline, the volume and what comes next. Switch it on under General in the settings.",
                "Song Info, in the menu of every song: the format and quality of the file, how it’s streamed, where else you have it, when it came out and how often you’ve played it.",
                "Filters for albums, artists, songs, playlists and collections: played or not, rating, genre, decade, quality and what’s downloaded, plus your own rules such as “not played in the last year”. Save the ones you like.",
                "Swipe over songs with two fingers on iPhone and iPad to choose several at once.",
                "Undo in the equalizer: ⌘Z takes back one change after the other, and Escape puts a dot back while you drag it.",
            ]),
            .init(kind: .better, notes: [
                "The sleep timer lets the song finish, fades out softly, and the cover tells you why it’s quiet. If you’d rather have it stop right on time, switch that off in its menu.",
                "Songs start sooner, and on a bad connection the music pauses less often and doesn’t stutter.",
                "The faster you swipe the big player down, the sooner it’s closed. It doesn’t stop on the way and turns into the small one without a flash.",
                "On the Mac, the cover stays sharp and in one piece while the big player opens and closes, and the movement no longer starts with a jump.",
                "Lists run out softly behind titles, search fields and buttons, and go right up to the edge where there is one. In the settings too.",
                "Movements are smoother on iPhones that can show 120 pictures a second.",
                "The queue on the Mac: songs are gone as soon as you click the x, sorting follows the pointer, and switching to the history is smooth.",
                "Lyrics open faster on the Mac, and the timeline uses the room it has. Escape lets go of it without jumping.",
                "A new playlist opens right away. Deleting the one you’re looking at brings you back to the page before.",
                "In the settings on the Mac, everything that does something has a button you can see. Release notes also say at what time a version came out.",
            ]),
            .init(kind: .fixed, notes: [
                "Presets of the equalizer can be chosen from the menu on the Mac again, also while it’s off.",
                "If a song is too big for a slow connection, the app now really goes on with a smaller version instead of waiting for the original.",
                "Lyrics kept still, without lighting up word by word, after the settings had been open.",
                "When an album closes on iPhone, the top of the page behind it no longer changes at the last moment.",
                "The search field no longer flashes when you swipe back to it.",
                "Pressing twice in a row on iPhone and iPad no longer starts a song or opens the artist on a page that’s only just arriving, and never opens two pages on top of each other.",
                "Editing a shelf from its heading opens the right page at once.",
            ]),
        ]),
        Release(version: "1.7.0", day: (2026, 12, 29), time: (15, 3), headline: "Room on the iPad", groups: [
            .init(kind: .new, notes: [
                "viebTune is made for the iPad now. Sideways, the sidebar with your albums, artists and playlists stays beside every page. Upright, there are tabs at the top and a button that opens it.",
                "The small player on the iPad has what the Mac’s has: the timeline, shuffle and repeat, lyrics, karaoke, speakers, the queue and the menu for the song.",
                "With a keyboard on the iPad, the space bar plays and pauses, and the menu bar has the other shortcuts.",
                "Do something with several songs at once: queue them, download them, put them in a playlist or take them out. On the Mac, click them with ⌘ or ⇧. On iPhone and iPad, hold a song and choose Select.",
                "Start Radio, in the menu of a song, album or artist, plays more like it for as long as you listen.",
                "A sleep timer, in the menu of the player: the music fades out after a while, or stops after the song.",
                "Give a playlist a picture of your own under Edit Playlist.",
            ]),
            .init(kind: .better, notes: [
                "The icon is wine red now.",
                "On a wide screen, lyrics and the queue open beside the cover.",
                "On the iPhone, the player closes more smoothly: its lower edge comes to rest together with the upper one.",
                "Smaller collections aren’t split up by first letter any more when there’s room to see them at a glance.",
            ]),
            .init(kind: .fixed, notes: [
                "Autoplay also finds something when you start a single song while the first one of a queue is playing.",
            ]),
        ]),
        Release(version: "1.6.0", day: (2026, 12, 28), time: (17, 59), headline: "Out in the open", groups: [
            .init(kind: .new, notes: [
                "viebTune for the Mac is on GitHub, free for everyone. From now on it can update itself: it asks once, and you can change that under About.",
            ]),
            .init(kind: .fixed, notes: [
                "People who open viebTune for the first time see the welcome again.",
            ]),
        ]),
        Release(version: "1.5.31", day: (2026, 12, 28), time: (16, 37), headline: "Pin what you love", groups: [
            .init(kind: .new, notes: [
                "On the Mac, albums, artists and collections can be pinned to the sidebar: choose Pin to Sidebar in their menu. Drag them out to remove them.",
                "Playlists in the sidebar show their picture.",
            ]),
            .init(kind: .better, notes: [
                "The windows for adding songs to a playlist and for editing one are redesigned on the Mac, with a wide search field.",
                "On iPhone, the buttons at the top lie behind an open album. Swipe it away and they’re simply there, and the cover flies back into its place.",
                "On iPhone, the big player closes in one movement, without an empty stretch below the cover.",
            ]),
            .init(kind: .fixed, notes: [
                "The sort menu is there in every playlist, also with a single song in it.",
                "On iPhone, a swipe back from the edge of the screen always counts. Now and then the album just stayed open.",
            ]),
        ]),
        Release(version: "1.5.30", day: (2026, 12, 28), time: (15, 44), headline: "Back without waiting", groups: [
            .init(kind: .better, notes: [
                "On iPhone, the big player closes faster, and the song’s name travels along with the cover.",
                "On iPhone, opening a page or starting music always feels the same under your finger, wherever you press.",
            ]),
            .init(kind: .fixed, notes: [
                "On iPhone, going back right after opening an album brings the buttons at the top back at once, and the next cover can be pressed. Until now, that took more than a second.",
            ]),
        ]),
        Release(version: "1.5.29", day: (2026, 12, 28), time: (13, 19), headline: "A softer landing", groups: [
            .init(kind: .better, notes: [
                "On iPhone, the big player slows down gently and turns into the small one, instead of stopping short above it.",
                "In What’s New on iPhone, All Requests is a button within reach of the thumb, and the list fades out behind it.",
                "The turning record in About uses less power, and rests while you’re in another window.",
            ]),
            .init(kind: .fixed, notes: [
                "On iPhone, the cover flies straight to its place in the small player. It used to drift aside and lose its corner.",
            ]),
        ]),
        Release(version: "1.5.28", day: (2026, 12, 28), time: (11, 0), headline: "Full screen without the grey bar", groups: [
            .init(kind: .better, notes: [
                "On iPhone, the settings look like the system’s own: plain cards on a grey page, without outlines.",
                "The big turning record is back at the top of About.",
            ]),
            .init(kind: .fixed, notes: [
                "On the Mac, full screen had a grey bar across the top. Pages now run up to the edge, as they do in a window.",
            ]),
        ]),
        Release(version: "1.5.27", day: (2026, 12, 28), time: (8, 46), headline: "Tidier lists", groups: [
            .init(kind: .better, notes: [
                "On iPhone, rows fade out softly under the title when you add songs or edit a playlist.",
                "With very large text, long choices in the settings stay inside their card.",
                "On the Mac, the open page always stays in sight in the sidebar of the settings.",
            ]),
        ]),
        Release(version: "1.5.26", day: (2026, 12, 28), time: (8, 10), headline: "Now in German too", groups: [
            .init(kind: .new, notes: [
                "viebTune speaks German. It follows the language of your device, or the one you choose for the app in the system’s settings.",
                "Settings and About look and work the same as in our other apps. Search finds every setting, in English and German.",
                "Servers and Lidarr show at a glance whether they’re connected.",
            ]),
            .init(kind: .better, notes: [
                "Dates and times are written the same way everywhere: 28.12.2026 and 14:05.",
                "Adding songs to a playlist on iPhone, Add stays in sight while you search.",
            ]),
            .init(kind: .fixed, notes: [
                "On iPhone, Create in the question for a new playlist needed a second tap.",
                "On iPhone, the buttons to add songs to a playlist and to edit it were cut off.",
            ]),
        ]),
        Release(version: "1.5.25", day: (2026, 12, 28), time: (6, 33), headline: "Ratings everywhere, and a smoother way back", groups: [
            .init(kind: .new, notes: [
                "One switch turns ratings on or off for the whole app. On, you can rate, sort and filter songs, albums and artists, and find them all on their own page in the library.",
                "Playlists have an editor: change the name and the order, take songs out, and search for songs to add. Adding something twice asks first.",
                "Settings have a General page, and the Mac shows them in their own window.",
                "Once in a while, the app can show a notice about an important update. You can turn that off under General.",
            ]),
            .init(kind: .better, notes: [
                "Empty pages, a missing server and Offline Mode say what’s going on and what you can do about it.",
                "On the Mac, downloads start at once, and wait for a server that’s away instead of giving up.",
            ]),
            .init(kind: .fixed, notes: [
                "On iPhone, the buttons at the top are back right after you swipe back from an album, and you can open the next one at once.",
                "Wiping down the big player works every time, and it closes smoothly into the small one.",
            ]),
        ]),
        Release(version: "1.5.24", day: (2026, 12, 28), time: (1, 32), headline: "Tidier requests", groups: [
            .init(kind: .better, notes: [
                "Request buttons are as wide as their cover and stay that way. They change smoothly from Request to Requested, and fill up while something downloads.",
                "On iPhone, choosing an artist in the player closes it right away.",
            ]),
            .init(kind: .fixed, notes: [
                "Pressing the names of a song with several artists could open an empty bubble. The names are there at once now, and one that isn’t in your library leads straight to its search.",
                "Request buttons under small covers no longer lie over each other.",
                "Artists with a tall picture under Not in Your Library no longer push their name and button down.",
            ]),
        ]),
        Release(version: "1.5.23", day: (2026, 12, 22), time: (12, 3), headline: "Cleaner on the way back", groups: [
            .init(kind: .fixed, notes: [
                "On the Mac, going back to Home left the page’s magnifying glass beside the bell for a moment. It now goes at once.",
                "While the page before slid back in, a strip of the old one showed at the right edge.",
            ]),
        ]),
        Release(version: "1.5.22", day: (2026, 12, 22), time: (11, 55), headline: "Swipe back", groups: [
            .init(kind: .new, notes: [
                "On the Mac, swipe right with two fingers on the trackpad to go back from a page, as in Safari. Over songs, the same swipe still adds to the queue.",
            ]),
            .init(kind: .better, notes: [
                "On the Mac, Esc empties a search field and stays in it. Pressed again, it leaves the field.",
            ]),
            .init(kind: .fixed, notes: [
                "A swipe on a song that the system interrupts no longer adds the song to the queue.",
            ]),
        ]),
        Release(version: "1.5.21", day: (2026, 12, 21), time: (19, 50), headline: "Settings you can find", groups: [
            .init(kind: .new, notes: [
                "Search in the settings. Type what you have in mind, like “dark mode”, “wifi” or “clear cache”: it knows other words for things and forgives typos. Opening a result leads to the setting and lights it up.",
                "On the Mac, ⌘F puts the cursor in the field, the arrow keys go through the results and Return opens one.",
            ]),
        ]),
        Release(version: "1.5.20", day: (2026, 12, 21), time: (15, 10), headline: "A tidier lock screen", groups: [
            .init(kind: .better, notes: [
                "On iPhone, the star on the lock screen is now off until you want it: Settings › Playback › Star on Lock Screen. When it’s off, nothing is in its place.",
            ]),
            .init(kind: .fixed, notes: [
                "Asked for by Siri or a car, shuffle and repeat now go to what was asked for instead of just the next setting.",
            ]),
        ]),
        Release(version: "1.5.19", day: (2026, 12, 21), time: (12, 27), headline: "Changed your mind?", groups: [
            .init(kind: .new, notes: [
                "On the Mac, Escape while you drag something to sort it puts it smoothly back where it was: songs in the queue, entries in the sidebar and shelves in Customize Home.",
            ]),
            .init(kind: .fixed, notes: [
                "Hold a dragged song at the top or bottom of a long queue and the queue scrolls along.",
            ]),
        ]),
        Release(version: "1.5.18", day: (2026, 12, 20), time: (18, 20), headline: "Calm covers", groups: [
            .init(kind: .better, notes: [
                "On the Mac, the ••• button is the last one in the play bar.",
                "The speaker’s sound waves draw themselves out and back in, and are gone while it’s muted.",
                "The volume glides when you change it with ⌘↑ and ⌘↓.",
            ]),
            .init(kind: .fixed, notes: [
                "Shelves shown as a grid, like Recently Added, stay still while the queue or lyrics open or the window changes its size. Covers that need another row glide there.",
                "The slash of the muted speaker was much too thick in the play bar.",
            ]),
        ]),
        Release(version: "1.5.17", day: (2026, 12, 20), time: (18, 10), headline: "A steadier speaker", groups: [
            .init(kind: .better, notes: [
                "On the Mac, the speaker stays still when the volume changes: its waves light up and dim, and a slash is drawn across it when you mute.",
            ]),
        ]),
        Release(version: "1.5.16", day: (2026, 12, 20), time: (17, 14), headline: "Search ready sooner", groups: [
            .init(kind: .better, notes: [
                "After the app opens, searching through all your songs is ready about four times sooner, and it costs the battery less. It finds exactly what it found before.",
            ]),
        ]),
        Release(version: "1.5.15", day: (2026, 12, 20), time: (17, 2), headline: "Quicker off the mark", groups: [
            .init(kind: .better, notes: [
                "The app opens a little quicker: the sound system wakes up in the background instead of holding up the window.",
                "The first search in a large library doesn’t wait: what it searches through is prepared as soon as your library is in.",
                "Going back to Albums or Artists finds them sorted already.",
            ]),
        ]),
        Release(version: "1.5.14", day: (2026, 12, 20), time: (14, 55), headline: "Frosted after quick switches", groups: [
            .init(kind: .fixed, notes: [
                "On iPhone, switching quickly between Albums and Artists in Genres, Moods and Styles no longer leaves the tiles under the switch unblurred.",
            ]),
        ]),
        Release(version: "1.5.13", day: (2026, 12, 20), time: (14, 47), headline: "The queue edge, in between", groups: [
            .init(kind: .better, notes: [
                "On iPhone, songs are gone again under most of Queue and History, and fade in just under its lower edge.",
            ]),
        ]),
        Release(version: "1.5.12", day: (2026, 12, 20), time: (14, 39), headline: "A softer queue edge", groups: [
            .init(kind: .better, notes: [
                "On iPhone, songs in the queue and history fade out slowly as they scroll up under Queue and History, instead of being cut off right below it.",
            ]),
        ]),
        Release(version: "1.5.11", day: (2026, 12, 20), time: (14, 30), headline: "Room beside the speaker", groups: [
            .init(kind: .fixed, notes: [
                "Beside the big lyrics, the volume slider no longer touches the speaker’s circle.",
            ]),
        ]),
        Release(version: "1.5.10", day: (2026, 12, 20), time: (14, 26), headline: "An honest empty Home", groups: [
            .init(kind: .better, notes: [
                "When Home has nothing to show it says why: your server can’t be reached, you’re offline, your library is empty, or your shelves find nothing.",
                "Offline, it offers to try again or to go online. The page sits in the middle and looks the part.",
            ]),
        ]),
        Release(version: "1.5.9", day: (2026, 12, 20), time: (14, 8), headline: "A clean mute button", groups: [
            .init(kind: .fixed, notes: [
                "The speaker beside the volume slider no longer sits in a grey disc.",
            ]),
        ]),
        Release(version: "1.5.8", day: (2026, 12, 20), time: (14, 0), headline: "Smooth mute", groups: [
            .init(kind: .fixed, notes: [
                "Muting right after moving the volume slider glides down like any other time, instead of jumping.",
                "In What’s New, a long list no longer runs under All Requests at the bottom.",
            ]),
        ]),
        Release(version: "1.5.7", day: (2026, 12, 20), time: (13, 52), headline: "The bell, as in GlassFin", groups: [
            .init(kind: .better, notes: [
                "The bell works as in GlassFin: on the Mac it’s a glass button in the toolbar on Home, its dot turns red when something is new and goes as soon as you open it, and what’s new keeps its dot in the list while it’s open.",
                "What’s New is tidier, with All Requests at the bottom.",
            ]),
        ]),
        Release(version: "1.5.6", day: (2026, 12, 20), time: (13, 35), headline: "Clear what’s new", groups: [
            .init(kind: .new, notes: [
                "What’s New has a Clear button: what’s there now goes, so whatever shows up afterwards is what changed. The bell gets its red dot again as soon as something does.",
            ]),
            .init(kind: .fixed, notes: [
                "Quiet buttons like Show All Requests, Clear All and Search Again no longer look greyed out.",
                "Release times are when a version was installed, never a few minutes ahead.",
            ]),
        ]),
        Release(version: "1.5.5", day: (2026, 12, 20), time: (13, 31), headline: "All there at the end", groups: [
            .init(kind: .better, notes: [
                "Customize Home is liquid glass, the same size as in GlassFin, and no longer half faded out when you’ve scrolled all the way down.",
            ]),
        ]),
        Release(version: "1.5.4", day: (2026, 12, 20), time: (12, 53), headline: "Autoplay that stays on course", groups: [
            .init(kind: .better, notes: [
                "Autoplay goes by the last few songs someone chose, never by its own picks, so it doesn’t drift further and further away. When you add something new, what it had waiting is chosen again.",
                "In the queue, Autoplay is only a heading while it’s on, with its songs under it. It’s switched in the queue’s menu, and the heading comes and goes together with its songs.",
            ]),
            .init(kind: .fixed, notes: [
                "Rows of covers on Home no longer lose covers while the queue or lyrics panel opens and closes on the Mac.",
            ]),
        ]),
        Release(version: "1.5.3", day: (2026, 12, 20), time: (12, 40), headline: "Swipe to play next", groups: [
            .init(kind: .better, notes: [
                "Swiping a song to the left plays it next, to the right adds it to the end of the queue, in History too. Downloads are in the menu.",
            ]),
            .init(kind: .fixed, notes: [
                "In the queue on iPhone, the swipe buttons keep the same distance from the edge as everywhere else, and Remove from Queue shows the same minus as in the menu.",
            ]),
        ]),
        Release(version: "1.5.2", day: (2026, 12, 20), time: (12, 34), headline: "The whole album, song first", groups: [
            .init(kind: .new, notes: [
                "Download in a song’s menu can also take its whole album or everything by the artist, and an album’s menu its artist. The song or album you started from comes first.",
                "Requests are split into Downloading, Looking For and In Library, instead of one long list. What has arrived opens with a tap, and Clear All empties that part.",
                "On iPhone, Search has the gear too, and its large title moves up into the bar as you scroll, while the search field stays at the top.",
            ]),
            .init(kind: .better, notes: [
                "On iPhone, the bell and the gear are one piece of glass that stays in place from tab to tab. On Home the bell grows out of it.",
                "Switching lyrics between left and centered snaps across instead of drifting.",
                "Find in a page grows only to the left, its right end staying where it is.",
                "Under the Queue and History switch, and under Albums and Artists in genres, the list no longer shows through.",
                "Customize Home at the bottom of Home is liquid glass on iPhone.",
                "Greyed-out buttons with a red trash can, like Clear Up Next on an empty queue, grey out their icon too.",
            ]),
            .init(kind: .fixed, notes: [
                "On iPhone, switching between lyrics and the queue no longer makes the album year blink in and out under the title.",
                "On iPhone, the bell no longer has a second background, and the gear no longer jumps when you switch to Library.",
            ]),
        ]),
        Release(version: "1.5.1", day: (2026, 12, 19), time: (17, 28), headline: "Questions where you tap", groups: [
            .init(kind: .fixed, notes: [
                "On iPhone, asking whether to request all of an artist's albums now comes out of the Request button you tapped, not the middle of the screen.",
                "On iPhone, the Lidarr part of Settings no longer has a big empty space under the status.",
            ]),
        ]),
        Release(version: "1.5.0", day: (2026, 12, 19), time: (17, 5), headline: "Follow your requests", groups: [
            .init(kind: .new, notes: [
                "A Requests page in the sidebar (on iPhone under Library) shows what's downloading, what you asked for, what Lidarr is still looking for, and what has arrived. Ask Lidarr to search again from there.",
                "A bell at the top of Home shows your latest requests and what was added to your library in the last two weeks. A red dot means something new. When a request arrives in your library, you get a notification.",
                "Lidarr behind Cloudflare Access can also use a service token instead of signing in with the browser.",
            ]),
            .init(kind: .better, notes: [
                "Setting up Lidarr is clearer: one field each for address and API key, a Paste button, and plain messages when something is wrong.",
                "The sign-in browser shows the page's address and how far it has loaded, with Reload and Cancel. Sign-in pages that open a second window now work.",
                "On the Mac, the volume in the play bar is only a speaker now. Click it for the slider.",
                "Covers of albums not in your library load reliably.",
            ]),
            .init(kind: .fixed, notes: ["Signing in to Lidarr on iPhone works: the sign-in page now sees a normal Safari."]),
        ]),
        Release(version: "1.4.2", day: (2026, 12, 19), time: (16, 25), headline: "Cover and names in line", groups: [
            .init(kind: .better, notes: ["In the play bar, the cover sits a little further in and is a touch bigger. Song, artist and album fit beside it without reaching past it."]),
        ]),
        Release(version: "1.4.1", day: (2026, 12, 19), time: (16, 16), headline: "A new play bar", groups: [
            .init(kind: .new, notes: ["Lidarr behind Cloudflare Access works: viebTune opens a small browser window to sign in, keeps the pass, and asks again when it runs out."]),
            .init(kind: .better, notes: ["On the Mac, the play bar shows the cover on the left with song, artist and album with year beneath each other. The controls sit in the middle, above the timeline."]),
        ]),
        Release(version: "1.4.0", day: (2026, 12, 19), time: (16, 2), headline: "Ask for what's missing", groups: [
            .init(kind: .new, notes: [
                "Connect Lidarr under Settings › Requests. Search then also shows albums and artists that aren't on your server yet, and you can request them with one click.",
                "Each request shows how far it is: requested, downloading with its percentage, and coming soon once it's downloaded and waiting for your server.",
            ]),
            .init(kind: .better, notes: ["Customize Home moved to the end of the Home page, as a plain button."]),
        ]),
        Release(version: "1.3.1", day: (2026, 12, 19), time: (15, 36), headline: "Straight to where you click", groups: [
            .init(kind: .fixed, notes: ["Clicking or dragging in the play bar's timeline goes straight there and stays. It used to jump back for a moment first. The times beside it follow along while you hold."]),
        ]),
        Release(version: "1.3.0", day: (2026, 12, 19), time: (11, 45), headline: "Now called viebTune", groups: [
            .init(kind: .new, notes: ["The app has a new name: viebTune. You stay signed in, and your downloads, history and settings are all still there."]),
        ]),
        Release(version: "1.2.3", day: (2026, 12, 17), time: (23, 41), headline: "Quick to hold again", groups: [
            .init(kind: .fixed, notes: ["Held buttons open their bubble as quickly as before, a little quicker even. Sliding onto it and letting go still chooses it.", "“Not synced” above lyrics without timing is readable again. It was lost in the fade at the top."]),
        ]),
        Release(version: "1.2.2", day: (2026, 12, 17), time: (23, 36), headline: "Hold, slide, let go", groups: [
            .init(kind: .better, notes: ["Holding play, next or previous opens its bubble as before. Now you can keep holding, slide onto the bubble and let go there to choose it."]),
        ]),
        Release(version: "1.2.1", day: (2026, 12, 17), time: (23, 35), headline: "Times in the history", groups: [
            .init(kind: .fixed, notes: ["In the history, only the song playing right now shows its bars. Earlier plays of the same song keep their time."]),
        ]),
        Release(version: "1.2.0", day: (2026, 12, 17), time: (23, 30), headline: "Songs that melt into each other", groups: [
            .init(kind: .new, notes: [
                "AutoMix and Mix Into work like a DJ now: the songs slide to the same tempo, beat on beat, and go over into each other slowly, bass, middle and treble one after the other.",
                "Songs that have nothing in common meet in a soft cloud of the last notes, tuned to the new song, which then comes in on the beat.",
                "When lyrics change their side or size, every word glides to its new place.",
            ]),
            .init(kind: .better, notes: [
                "The progress bar glides to the start of a new song instead of jumping.",
                "The play bar moves as one piece while the queue or lyrics open beside it.",
                "On iPhone, Queue and History are the system’s own switch. The … and aA buttons in the player are plain symbols.",
                "On iPhone, songs in the queue swipe like everywhere else. You can scroll from the handles too: hold one to move its song. The list fades out behind the progress bar.",
                "Covers open more calmly: only the cover travels, the rest of the page fades in.",
                "Play counts line up underneath each other, whatever the number.",
                "More room around the round buttons of the player, between page titles and the title bar, and beside the letters at the edge.",
                "This page tells the time of each version too.",
                "Whatever is in the middle of a page stays there while the sidebar, the queue, the window or the covers change their size.",
            ]),
            .init(kind: .fixed, notes: [
                "Small windows: nothing is cut off at the sides any more, buttons stay out of the » menu, the queue lies over the page where there’s no room beside it, and the sidebar’s entries fade out above Settings.",
                "The magnifying glass in the title bar puts the cursor into its field right away.",
                "Switches that are on are green, also in windows that aren’t in front. They looked switched off.",
                "Pictures of Plex users are kept instead of loading every time.",
                "On iPhone, pulling the cover size quickly to its end taps once, not twice.",
                "A cover on its way back lands where its card really is, also after the sidebar was closed.",
            ]),
        ]),
        Release(version: "1.1.4", day: (2026, 12, 17), time: (22, 21), headline: "Two voices at once", groups: [
            .init(kind: .better, notes: ["When a line and the one behind it are sung together, their words light up side by side, each at its own pace. They used to take turns."]),
        ]),
        Release(version: "1.1.3", day: (2026, 12, 17), time: (22, 9), headline: "A quicker mute", groups: [
            .init(kind: .better, notes: ["Muting moves the volume bar faster and more smoothly."]),
        ]),
        Release(version: "1.1.2", day: (2026, 12, 17), time: (22, 4), headline: "One cover, one movement", groups: [
            .init(kind: .better, notes: [
                "On iPhone, the cover you tap becomes the cover of the page it opens, and goes back the same way. There used to be two of them on the way.",
                "Muting moves the volume bar about twice as fast.",
                "A double click on the edge of the sidebar brings back its usual width instead of the widest one.",
                "Marks for downloaded music are light grey again, and the filled button on iPhone is white.",
                "Shelves with rows take only as much room below as they need.",
                "The letters beside long lists stop a little lower, so the letter you chose is easy to read.",
                "Esc closes the reader.",
            ]),
            .init(kind: .fixed, notes: [
                "Long lines of lyrics no longer break differently once they’re sung, and nothing flickers from one line to the next.",
                "The buttons above the big lyrics move along with the queue instead of jumping.",
                "On iPhone, the title of Search is there at once when you come back.",
                "Held covers keep their own corners, and the line under a held row fades away.",
                "On artist and album pages, About no longer slides through what’s still loading.",
            ]),
        ]),
        Release(version: "1.1.1", day: (2026, 12, 17), time: (21, 13), headline: "Scrolling that listens", groups: [
            .init(kind: .fixed, notes: [
                "On the Mac, lyrics, albums and artists scroll every time. Song rows on pages underneath used to take the scrolling away.",
                "Starting a scroll a little sideways no longer makes the page ignore it.",
                "Looking back a few lines in the lyrics, you’re no longer pulled away again.",
            ]),
            .init(kind: .better, notes: [
                "Swiping songs on the Mac looks and feels like on iPhone.",
                "The reader for longer texts fades out at the bottom, with Done floating over it.",
                "Album texts have a heading, and Read More lines up with them.",
            ]),
        ]),
        Release(version: "1.1.0", day: (2026, 12, 17), time: (19, 56), headline: "Smoother everywhere", groups: [
            .init(kind: .new, notes: [
                "A start screen worth looking at, and Home opens straight away while your server is still connecting.",
                "About an artist: a few lines on the page, the whole story in a reader of its own.",
                "Mix In Now starts the next song over the one that’s playing.",
                "This page.",
            ]),
            .init(kind: .better, notes: [
                "Muting glides down and back up, both the bar and the sound.",
                "Pause and play can fade slowly, over up to ten seconds.",
                "Title, artist and cover melt into the next song’s.",
                "On iPhone, a shorter swipe is enough to add a song to the queue, and the button behind it is no longer cut off.",
                "Album and artist pages have their colours from the first moment they open.",
                "Coming back to a page, it’s simply there instead of fading in again.",
                "The search field on iPhone’s search page is always in sight.",
                "Lists also tell how many albums or songs are in a collection or playlist.",
            ]),
            .init(kind: .fixed, notes: [
                "Clicking Home with an album open closes it and goes back to Home.",
                "The search button no longer goes missing after opening an album.",
                "The columns of album lists line up.",
            ]),
        ]),
        Release(version: "1.0.0", day: (2026, 12, 17), time: (17, 37), headline: "The first one", groups: [
            .init(kind: .new, notes: [
                "Your music from Plex and Jellyfin, several servers side by side, on Mac and iPhone.",
                "Downloads for the road, in the original or a smaller size.",
                "Lyrics that follow the song, and karaoke that takes the voice out of it.",
                "Smooth transitions and AutoMix, an equalizer and even loudness.",
                "A Home page made of your own shelves, plus history, moods, genres and folders.",
            ]),
        ]),
    ]
}
