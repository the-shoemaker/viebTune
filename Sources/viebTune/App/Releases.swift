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

    var date: String {
        var place = Calendar(identifier: .gregorian)
        place.timeZone = TimeZone(secondsFromGMT: 3600) ?? .current
        let date = place.date(from: DateComponents(year: day.0, month: day.1, day: day.2, hour: time.0, minute: time.1)) ?? .now
        return date.formatted(.dateTime.day().month(.wide).year().hour().minute())
    }
    static var latest: Release { all[0] }

    static let all = [
        Release(version: "1.3.0", day: (2026, 12, 19), time: (11, 45), headline: "Now called viebTune", groups: [
            .init(kind: .new, notes: ["viebOmatics is now viebTune. You stay signed in, and your downloads, history and settings are all still there."]),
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
