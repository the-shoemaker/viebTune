import SwiftUI

/// Stops the music by itself: at a certain time, or when the song is over.
@MainActor @Observable
final class SleepTimer {
    static let shared = SleepTimer()
    enum Goal: Equatable { case at(Date), songEnd }
    private(set) var goal: Goal?
    @ObservationIgnored private var timer: Timer?

    var waitsForSongEnd: Bool { goal == .songEnd }
    /// For the menu, short enough for one line.
    var told: String? {
        switch goal {
        case .at(let date): say("Stops at \(PartDate.time(date))")
        case .songEnd: say("Stops After This Song")
        case nil: nil
        }
    }

    func set(minutes: Double) {
        let date = Date().addingTimeInterval(minutes * 60)
        change(.at(date))
        // The last sound is out at that time, so the fade begins a little earlier.
        let new = Timer(fire: date.addingTimeInterval(-Player.fadeLength), interval: 0, repeats: false) { _ in MainActor.assumeIsolated { SleepTimer.shared.fire(date) } }
        timer = new
        RunLoop.main.add(new, forMode: .common)
        LibraryStore.shared.notice = say("The music fades out at \(PartDate.time(date)).")
    }

    func stopAfterSong() {
        change(.songEnd)
        LibraryStore.shared.notice = say("The music stops after this song.")
    }

    func turnOff() { change(nil) }

    private func change(_ new: Goal?) {
        Haptics.tick()
        timer?.invalidate(); timer = nil
        goal = new
        Player.shared.sleepChanged()
    }

    private func fire(_ date: Date) {
        goal = nil; timer = nil
        // The device slept past it, with the music paused: whoever starts it again wants to hear something.
        guard Date().timeIntervalSince(date) < 20 else { return }
        Player.shared.fadeOut()
    }

    /// The song it waited for is over. True if this was on.
    func songEnded() -> Bool {
        guard waitsForSongEnd else { return false }
        goal = nil
        return true
    }
}

struct SleepMenu: View {
    private var sleep: SleepTimer { .shared }
    var body: some View {
        Menu(sleep.told ?? say("Sleep Timer"), systemImage: "moon.zzz") {
            if sleep.goal != nil { Button("Turn Off", systemImage: "xmark") { sleep.turnOff() }; Divider() }
            ForEach([15, 30, 45, 60, 90], id: \.self) { n in Button("In \(n) Minutes") { sleep.set(minutes: Double(n)) } }
            Divider()
            Button("After This Song") { sleep.stopAfterSong() }
        }
    }
}
