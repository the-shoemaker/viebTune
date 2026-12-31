import Foundation
import Observation

/// Both channels as one: for everything, or for single songs with odd stereo (old recordings, some remasters).
/// A song is remembered by its exact file, so other versions of it stay as they are. Servers have no place for it: it's kept here, and with SettingsSync on your other devices.
@MainActor @Observable
final class Mono {
    static let shared = Mono()
    private(set) var songs = Set(UserDefaults.standard.stringArray(forKey: "monoSongs") ?? [])
    var everything = UserDefaults.standard.bool(forKey: "monoEverything") {
        didSet { UserDefaults.standard.set(everything, forKey: "monoEverything"); Player.shared.soundChanged() }
    }

    private func name(_ track: Item) -> String? { LibraryStore.shared.client?.cacheName(for: track).map(AudioCache.fileName) }
    func has(_ track: Item) -> Bool { name(track).map(songs.contains) ?? false }
    func applies(to track: Item) -> Bool { everything || has(track) }
    func set(_ track: Item, _ on: Bool) {
        guard let name = name(track) else { return }
        take([(name, on)])
    }
    /// Also from your other devices.
    func take(_ news: [(name: String, on: Bool)]) {
        for (name, on) in news { if on { songs.insert(name) } else { songs.remove(name) } }
        UserDefaults.standard.set(Array(songs), forKey: "monoSongs")
        Player.shared.soundChanged()
    }
}

/// Any song, with both channels saying the same.
final class MonoDecoder: SongDecoder {
    private let inner: any SongDecoder
    private var voice: [Float] = []
    private var sung = false

    init(_ inner: any SongDecoder) { self.inner = inner }

    func decode(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) throws -> Int {
        let n = try inner.decode(left, right, frames: frames)
        for i in 0..<n { let x = (left[i] + right[i]) * 0.5; left[i] = x; right[i] = x }
        sung = false
        if n > 0, let voices = inner.voices {
            if voice.count < n { voice = .init(repeating: 0, count: n) }
            for i in 0..<n { voice[i] = (voices.left[i] + voices.right[i]) * 0.5 }
            sung = true
        }
        return n
    }
    /// `voice` only changes in `decode`, so the address holds until the next call.
    var voices: Voices? { sung ? voice.withUnsafeBufferPointer { p in p.baseAddress.map { Voices(left: $0, right: $0) } } : nil }
    func seek(_ seconds: Double) -> Bool { inner.seek(seconds) }
    var duration: Double { inner.duration }
    var codec: String { inner.codec }
    var sampleRate: Int { inner.sampleRate }
    var bits: Int { inner.bits }
    var channels: Int { inner.channels }
}
