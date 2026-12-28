import SwiftUI

/// What pages show besides the essentials. Pages behind the settings window change smoothly along with the switches.
@MainActor @Observable
final class Extras {
    static let shared = Extras()
    /// Stars or hearts, and everything that goes with them. Off: nothing in the app says anything about ratings.
    var ratings = UserDefaults.standard.object(forKey: "showsRatings") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(ratings, forKey: "showsRatings")
            Player.shared.updateLockButton()
            guard !ratings else { return }
            // Pages sorted by rating go back to their usual order.
            for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix("sort.") && (value as? String)?.hasPrefix("rating") == true { UserDefaults.standard.removeObject(forKey: key) }
            Navigator.shared.leave(.rated)
        }
    }
    var year = UserDefaults.standard.bool(forKey: "showsYear") { didSet { UserDefaults.standard.set(year, forKey: "showsYear") } }
    var plays = UserDefaults.standard.bool(forKey: "showsPlays") { didSet { UserDefaults.standard.set(plays, forKey: "showsPlays") } }
    var topSongs = UserDefaults.standard.object(forKey: "showsTopSongs") as? Bool ?? true { didSet { UserDefaults.standard.set(topSongs, forKey: "showsTopSongs") } }

    /// Off: only albums, artists and playlists show that they're downloaded.
    var songMarks = UserDefaults.standard.object(forKey: "showsSongMarks") as? Bool ?? true { didSet { UserDefaults.standard.set(songMarks, forKey: "showsSongMarks") } }

    /// Seconds back and ahead within a song, beside play. 0: no button.
    var skipBack = UserDefaults.standard.integer(forKey: "skipBack") { didSet { UserDefaults.standard.set(skipBack, forKey: "skipBack") } }
    var skipAhead = UserDefaults.standard.integer(forKey: "skipAhead") { didSet { UserDefaults.standard.set(skipAhead, forKey: "skipAhead") } }
    /// The system has a symbol with the number for each of these.
    static let skips = [5, 10, 15, 30, 45, 60, 75, 90]

    /// For a switch in the settings.
    static func binding<Value>(_ what: ReferenceWritableKeyPath<Extras, Value>) -> Binding<Value> {
        Binding(get: { shared[keyPath: what] }, set: { on in withAnimation(.smooth(duration: 0.35)) { shared[keyPath: what] = on } })
    }
}
