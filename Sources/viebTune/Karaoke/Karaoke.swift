import Foundation
import Observation
import os
#if os(iOS)
import UIKit
#endif

/// Takes the voices out of what's playing, while it's playing: the current song from the playhead on, then the next one.
@MainActor @Observable
final class Karaoke {
    static let shared = Karaoke()

    private(set) var isOn = false
    /// The song you hear right now is without its voices.
    private(set) var isHeard = false
    /// How far along the current song is, 0…1.
    private(set) var progress = 0.0
    private(set) var problem: String?
    /// How much of the voices stays, 0…1. Heard at once.
    var level = UserDefaults.standard.object(forKey: "karaokeVoice") as? Double ?? 0 {
        didSet { UserDefaults.standard.set(level, forKey: "karaokeVoice"); applyLevel() }
    }
    private func applyLevel() {
        let loud = isOn ? Float(level) : 1
        Self.loudness.withLock { $0 = loud }
        Player.shared.voice = loud
    }

    private nonisolated static let loudness = OSAllocatedUnfairLock(initialState: Float(1))
    nonisolated static var voice: Float { loudness.withLock { $0 } }

    /// What's playing carries its voices separately, whether karaoke is on or not.
    private var isApart = false
    private var worker: Task<Void, Never>?
    /// Goes over everything again with the big network, behind the quick one.
    private var refiner: Task<Void, Never>?
    private var watch: Timer?
    private var wanted = false
    /// After turning it off, everything goes on silently for a while, so it's back at once.
    private var lingering: Task<Void, Never>?
    private static let lingers = Duration.seconds(45)

    /// How many upcoming songs are taken apart before it's their turn. 0: none.
    static var ahead: Int { UserDefaults.standard.object(forKey: "karaokeAhead") as? Int ?? 1 }
    /// Prepare songs even while karaoke is off, so turning it on works at once.
    static var always: Bool { UserDefaults.standard.bool(forKey: "karaokeAlways") }
    private var preparesAlways: Bool { Self.always && Self.ahead > 0 && KaraokeModel.shared.state == .ready && !ProcessInfo.processInfo.isLowPowerModeEnabled }

    /// Songs being worked on or finished, by file.
    private final class Shelf: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [(name: String, stems: Stems)] = []
        /// Seconds of music per second of work.
        private var speed = 4.0
        func stems(_ name: String?) -> Stems? { lock.withLock { all.first { $0.name == name }?.stems } }
        func stems(for item: AudioItem) -> Stems? {
            guard let name = item.cacheName else { return nil }
            return lock.withLock {
                if let i = all.firstIndex(where: { $0.name == name }) { let hit = all.remove(at: i); all.append(hit); return hit.stems }
                let new = Stems(item)
                all.append((name, new))
                if all.count > 4 { all.removeFirst() }
                return new
            }
        }
        func worked(_ seconds: Double, in time: Double) { lock.withLock { speed = speed * 0.6 + seconds / max(time, 0.01) * 0.4 } }
        /// How much has to be there before starting, so it never has to stop again.
        func needed(_ left: Double) -> Double { lock.withLock { min(left, max(speed > 1.8 ? 2.5 : 7, left * (1 - speed / 1.15) + 7 * max(0, 1.8 - speed))) } }
    }
    private nonisolated static let shelf = Shelf()
    private nonisolated static let running = OSAllocatedUnfairLock(initialState: false)

    private init() {}

    /// Someone is looking at the switch: get going, so it works at once.
    func expect() {
        guard !isOn, KaraokeModel.shared.state == .ready, Player.shared.currentAudio != nil else { return }
        linger()
        settingChanged()
    }

    private func linger() {
        lingering?.cancel()
        lingering = Task { try? await Task.sleep(for: Self.lingers); if !Task.isCancelled { stop() } }
    }

    func toggle() { isOn ? turnOff() : turnOn() }

    func turnOn() {
        guard !isOn else { return }
        guard KaraokeModel.shared.state == .ready else { wanted = true; return }
        isOn = true; problem = nil; progress = 0
        isHeard = isApart
        applyLevel()
        lingering?.cancel(); lingering = nil
        Self.running.withLock { $0 = true }
        work()
        swapped = .distantPast
        look()
        watch = .scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
    }

    func turnOff() {
        wanted = false
        guard isOn else { return }
        isOn = false
        watch?.invalidate(); watch = nil
        isHeard = false
        // The voices come back at full strength, which is the original.
        applyLevel()
        linger()
    }

    private func stop() {
        lingering = nil
        Self.running.withLock { $0 = false }
        settingChanged()
        // The rest of the song may not be done: carry on with the original then.
        if isApart, let item = Player.shared.currentAudio, Self.shelf.stems(item.cacheName)?.missing(from: Player.shared.position) != nil { Player.shared.refreshAudio(must: true) }
    }

    /// Starts or stops working, whatever is wanted now.
    func settingChanged() {
        if isOn || lingering != nil || preparesAlways { work() } else { worker?.cancel(); worker = nil; refiner?.cancel(); refiner = nil }
    }

    func modelArrived() { if wanted { wanted = false; turnOn() } else { settingChanged() } }

    /// Told by the player which kind of audio started.
    func started(_ details: AudioDetails) { 
        isApart = details.karaoke; isHeard = isApart && isOn
        if worker == nil { settingChanged() }
    }

    private var swapped = Date.distantPast
    private func look() {
        guard isOn else { return }
        guard let item = Player.shared.currentAudio else { progress = 0; return }
        guard let stems = Self.shelf.stems(item.cacheName) else { return }
        let share = stems.share
        if abs(share - progress) > 0.005 { progress = share }
        if stems.isBroken { if problem == nil { problem = say("This song can’t be taken apart.") } } else if problem != nil { problem = nil }
        let at = Player.shared.position
        if !isHeard, Player.shared.isPlaying, stems.isOpen, !stems.isBroken, stems.ready(from: at + 0.6) >= Self.shelf.needed(stems.duration - at), Date().timeIntervalSince(swapped) > 1.5 { swapped = Date(); Player.shared.refreshAudio() }
    }

    /// For the audio player: the song without its voices, if enough of it is ready. Any thread.
    nonisolated static func decoder(for item: AudioItem, at position: Double, needed: Double, alive: @escaping () -> Bool) -> (any SongDecoder, AudioDetails)? {
        guard let stems = shelf.stems(item.cacheName), stems.isOpen, !stems.isBroken else { return nil }
        let left = max(0, stems.duration - position)
        // With karaoke off, only a finished song will do: nobody is working on the rest.
        guard running.withLock({ $0 }) || stems.isFinished else { return nil }
        guard stems.ready(from: position) >= min(left, max(needed, shelf.needed(left))) - 0.1, let decoder = StemDecoder(stems, alive: alive) else { return nil }
        return (decoder, stems.details)
    }

    /// What to do next: the rest of this song, the following song, then the part you've already heard.
    private func task() -> (Stems, Double)? {
        guard isOn || lingering != nil || preparesAlways else { return nil }
        guard let item = Player.shared.currentAudio, let now = Self.shelf.stems(for: item) else { return nil }
        let at = Player.shared.position
        func open(_ stems: Stems, _ from: Double) -> Bool { !stems.isBroken && (!stems.isOpen || stems.missing(from: from) != nil) }
        // Until the voices are out, aim for where the song will be when the piece is done.
        let aim = isHeard ? at : min(at + 0.8, max(0, now.duration - 1))
        if open(now, aim) { return (now, aim) }
        // The following song in any case while it's on, or singing would have to wait for it.
        let coming = Player.shared.comingAudio(max(Self.ahead, isOn ? 1 : 0))
        if let next = coming.first, let stems = Self.shelf.stems(for: next), open(stems, 0) { return (stems, 0) }
        if open(now, 0) { return (now, 0) }
        guard ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return nil }
        // Further ones go straight to the disk. Once there, they don't need a place on the shelf.
        for item in coming.dropFirst() {
            guard let name = item.cacheName, !failed.contains(name), !SavedVoices.has(name), AudioCache.has(name) else { continue }
            if early?.item.cacheName != name { early = Stems(item) }
            if let early, open(early, 0) { return (early, 0) }
            if early?.isBroken == true { failed.insert(name) }
        }
        early = nil
        return nil
    }

    /// A song further down the queue, being prepared.
    private var early: Stems?
    private var failed: Set<String> = []
    /// Small enough to stay once it was needed.
    private var quick: QuickSeparator?

    private func work() {
        if refiner == nil { refine() }
        guard worker == nil else { return }
        worker = Task {
            while !Task.isCancelled {
                guard let (stems, from) = task() else { try? await Task.sleep(for: .milliseconds(400)); continue }
                do {
                    if !stems.isOpen {
                        guard let name = stems.item.cacheName, AudioCache.has(name) else { try? await Task.sleep(for: .milliseconds(400)); continue }
                        // Both take a moment, so at the same time.
                        async let network: Void = load()
                        try await Task.detached(priority: .userInitiated) { try stems.fill() }.value
                        try await network
                        look()
                        continue
                    }
                    try await load()
                    guard let quick, let piece = stems.missing(from: from) else { continue }
                    let began = Date()
                    try await Task.detached(priority: .userInitiated) { try await stems.separate(piece, with: quick, .quick) }.value
                    Self.shelf.worked(7, in: Date().timeIntervalSince(began))
                    look()
                    if stems.isFinished { save(stems) }
                } catch {
                    guard !Task.isCancelled else { return }
                    #if os(iOS)
                    if UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .seconds(1)); continue }
                    #endif
                    NSLog("Karaoke: \(error)")
                    if quick == nil { problem = say("Karaoke couldn’t start. \(error.localizedDescription)"); worker = nil; return }
                    stems.fail()
                }
            }
        }
    }

    private func load() async throws { if quick == nil { quick = try await QuickSeparator() } }

    private func save(_ stems: Stems) { Task.detached(priority: .utility) { do { try SavedVoices.save(stems) } catch { NSLog("Karaoke: \(error)") } } }

    /// What's worth doing better: what you're about to hear, then the next song, then the rest of this one so it can be kept.
    private func refinement(_ lead: Double) -> (Stems, Int)? {
        guard isOn || lingering != nil || preparesAlways, KaraokeModel.shared.fine == .ready, !ProcessInfo.processInfo.isLowPowerModeEnabled,
              ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue,
              let item = Player.shared.currentAudio, let now = Self.shelf.stems(item.cacheName), now.isOpen, !now.isBroken else { return nil }
        // Not before the quick one is through here: until then, every bit of power is needed to start.
        let at = Player.shared.position
        guard now.ready(from: at) > 14 else { return nil }
        let reach = Player.shared.isPlaying ? at + lead : at
        if reach < now.duration, let piece = now.missing(from: reach, .fine) { return (now, piece) }
        if let next = Player.shared.comingAudio(1).first, let stems = Self.shelf.stems(next.cacheName), stems.isFinished, !stems.isBroken, let piece = stems.missing(from: 0, .fine) { return (stems, piece) }
        return now.missing(from: 0, .fine).map { (now, $0) }
    }

    private func refine() {
        #if canImport(CoreAI)
        guard #available(macOS 27, iOS 27, *) else { return }
        refiner = Task {
            // Half a gigabyte: only while there's something to do.
            var network: Separator?, used = Date(), lead = 10.0, failures = 0
            while !Task.isCancelled, failures < 3 {
                #if os(iOS)
                // No graphics processor for apps in the background.
                if UIApplication.shared.applicationState == .background { try? await Task.sleep(for: .seconds(1)); continue }
                #endif
                guard let (stems, piece) = refinement(lead) else {
                    if Date().timeIntervalSince(used) > 60 { network = nil }
                    try? await Task.sleep(for: .milliseconds(500)); continue
                }
                do {
                    if network == nil { network = try await Separator() }
                    used = Date()
                    guard let network else { continue }
                    try await Task.detached(priority: .utility) { try await stems.separate(piece, with: network, .fine) }.value
                    // Far enough ahead to be done before it's heard.
                    lead = min(60, Date().timeIntervalSince(used) * 1.5 + 2)
                    used = Date(); failures = 0
                    if stems.isFine { save(stems) }
                } catch {
                    guard !Task.isCancelled else { return }
                    #if os(iOS)
                    if UIApplication.shared.applicationState != .active { continue }
                    #endif
                    // It still works without.
                    NSLog("Karaoke, refining: \(error)")
                    failures += 1
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
        #endif
    }
}
