import SwiftUI

/// Stops the music by itself: when the song is over, or after a while. Then it lets the song finish that's playing at that time, or fades out slowly.
@MainActor @Observable
final class SleepTimer {
    static let shared = SleepTimer()
    enum Goal: Equatable { case at(Date), songEnd }
    private(set) var goal: Goal?
    @ObservationIgnored private var timer: Timer?

    /// Nobody waits longer than this for a song to finish. With more left of it, it fades out.
    private static let patience = 5 * 60.0
    /// Slow enough that nobody wakes up from it.
    static let fade = 30.0
    /// Whether the song may finish when the time is up.
    var finishesSong = UserDefaults.standard.object(forKey: "sleepFinishesSong") as? Bool ?? true { didSet {
        guard finishesSong != oldValue else { return }
        UserDefaults.standard.set(finishesSong, forKey: "sleepFinishesSong")
        if case .at(let date) = goal { wait(for: date) }
    } }

    /// When it stopped the music, until it plays again. Also after a restart: in the morning, people wonder why it's quiet.
    private(set) var stopped: Date? = {
        let at = UserDefaults.standard.double(forKey: "sleptAt")
        return at > Date().timeIntervalSince1970 - 18 * 3600 ? Date(timeIntervalSince1970: at) : nil
    }()
    func hasStopped() { stopped = .now; UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "sleptAt") }
    func playsAgain() { if stopped != nil { stopped = nil; UserDefaults.standard.removeObject(forKey: "sleptAt") } }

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
        let date = Date().addingTimeInterval(minutes * 60), time = PartDate.time(date)
        change(.at(date))
        wait(for: date)
        LibraryStore.shared.notice = finishesSong ? say("At \(time), the song still finishes. Then it’s quiet.") : say("The music fades out at \(time).")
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

    private func wait(for date: Date) {
        timer?.invalidate()
        // The last sound is out at that time, so the fade begins a little earlier.
        let new = Timer(fire: finishesSong ? date : date.addingTimeInterval(-Self.fade), interval: 0, repeats: false) { _ in MainActor.assumeIsolated { SleepTimer.shared.fire(date) } }
        timer = new
        RunLoop.main.add(new, forMode: .common)
    }

    private func fire(_ date: Date) {
        timer = nil; goal = nil
        let player = Player.shared, left = player.duration - player.position
        // The device slept past it, with the music paused: whoever starts it again wants to hear something.
        guard Date().timeIntervalSince(date) < 20, player.isPlaying else { return }
        if finishesSong, player.duration > 0, left < Self.patience { goal = .songEnd; player.sleepChanged() }
        else { player.fadeOut(over: Self.fade, toSleep: true) }
    }

    /// The song it waited for is over. True if this was on.
    func songEnded() -> Bool {
        guard waitsForSongEnd else { return false }
        goal = nil
        return true
    }
}

#if !os(watchOS)
struct SleepMenu: View {
    var body: some View { Menu(SleepTimer.shared.told ?? say("Sleep Timer"), systemImage: "moon.zzz") { Choices() } }

    struct Choices: View {
        @Bindable private var sleep = SleepTimer.shared
        var body: some View {
            if let told = sleep.told { Section(told) { Button("Turn Off", systemImage: "xmark") { sleep.turnOff() } } }
            ForEach([15, 30, 45, 60, 90], id: \.self) { n in Button("In \(n) Minutes") { sleep.set(minutes: Double(n)) } }
            Toggle("Let the Song Finish", isOn: $sleep.finishesSong)
            Divider()
            Button("After This Song") { sleep.stopAfterSong() }
        }
    }
}

extension View {
    /// Over the cover of the song in the player, after the sleep timer has stopped it. On a small one there's only the moon.
    func tellsWhySilent(radius: CGFloat = 0) -> some View { overlay { SleepNote().clipShape(.rect(cornerRadius: radius, style: .continuous)) } }
}

private struct SleepNote: View {
    private var sleep: SleepTimer { .shared }
    private var stopped: Date? { Player.shared.isPlaying || Player.shared.track == nil ? nil : sleep.stopped }

    var body: some View {
        ZStack {
            if let stopped {
                GeometryReader { geo in
                    let side = min(geo.size.width, geo.size.height), words = min(max((side - 150) / 60, 0), 1)
                    ZStack {
                        Rectangle().fill(.black.opacity(0.58))
                        VStack(spacing: side * 0.035) {
                            Image(systemName: "moon.zzz.fill").font(.system(size: side * (0.44 - 0.28 * words)))
                            if words > 0 {
                                VStack(spacing: side * 0.012) {
                                    Text("Stopped by the sleep timer").font(.system(size: max(side * 0.05, 12), weight: .semibold))
                                    Text(PartDate.time(stopped)).font(.system(size: max(side * 0.042, 11))).foregroundStyle(.white.opacity(0.7)).monospacedDigit()
                                }
                                .multilineTextAlignment(.center).opacity(words)
                            }
                        }
                        .foregroundStyle(.white).padding(side * 0.06)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .transition(.opacity)
                .accessibilityElement(children: .ignore).accessibilityLabel("Stopped by the sleep timer")
            }
        }
        .animation(.smooth(duration: 0.6), value: stopped)
        .allowsHitTesting(false)
    }
}
#endif
