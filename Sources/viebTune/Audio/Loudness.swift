import Accelerate
import Foundation
import os

/// How loud songs are as a whole, measured once each (ITU-R BS.1770, like broadcasters and streaming services do) and kept on this device.
enum Loudness {
    /// What every song is brought to, in LUFS.
    static let target: Float = -14
    static var isOn: Bool { UserDefaults.standard.object(forKey: "evenVolume") as? Bool ?? true }

    private static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(AppInfo.folder).appendingPathComponent("loudness.json")
    /// Loudness in LUFS and the highest peak of each song.
    private struct State { var known: [String: [Float]]; var waiting = Set<String>() }
    private static let state = OSAllocatedUnfairLock(initialState: State(known: (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: [Float]].self, from: $0) } ?? [:]))
    private static let queue = DispatchQueue(label: "audio.loudness", qos: .utility)

    /// The factor for a song. Boosts stay small: quiet recordings would only get noisier.
    static func factor(_ cacheName: String?) -> Float {
        let decibels: Float = state.withLock { state in
            if let name = cacheName.map(AudioCache.fileName), let song = state.known[name], song.count == 2 {
                // Up only as far as the peaks allow, with one decibel for the limiter.
                return min(max(target - song[0], -14), 6, max(0, 1 - 20 * log10(max(song[1], 0.001))))
            }
            // Not measured yet: about what your other songs need.
            guard state.known.count >= 5 else { return -4 }
            return min(max(target - state.known.values.map { $0[0] }.sorted()[state.known.count / 2], -10), 0)
        }
        return pow(10, decibels / 20)
    }

    /// How loud it is as a whole, in LUFS, once it has been measured.
    static func level(_ cacheName: String) -> Float? { state.withLock { $0.known[AudioCache.fileName(cacheName)]?.first } }
    static func isKnown(_ cacheName: String) -> Bool { state.withLock { $0.known[AudioCache.fileName(cacheName)] != nil } }

    /// In the background, for a file that's completely here.
    static func measure(_ cacheName: String) {
        let name = AudioCache.fileName(cacheName)
        guard isOn, state.withLock({ $0.known[name] == nil && $0.waiting.insert(name).inserted }) else { return }
        queue.async {
            let level = AudioCache.has(cacheName) ? listen(cacheName) : nil
            let all: [String: [Float]]? = state.withLock { state in
                state.waiting.remove(name)
                guard let level else { return nil }
                state.known[name] = level
                return state.known
            }
            if let all, let data = try? JSONEncoder().encode(all) { try? data.write(to: file, options: .atomic) }
        }
    }

    static func listen(_ cacheName: String) -> [Float]? {
        let source = StreamSource(url: URL(fileURLWithPath: "/dev/null"), headers: [:], cacheName: cacheName)
        defer { source.cancel() }
        guard source.isComplete, let decoder = try? AudioDecoder(source: source, hint: "track", rate: 48_000) else { return nil }
        return level { try? decoder.decode($0, $1, frames: $2) }
    }

    /// Integrated loudness and peak of 48 kHz stereo. `read` fills both channels and tells how many frames it wrote.
    static func level(_ read: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Int?) -> [Float]? {
        let step = 4800 // a tenth of a second
        // The standard's two filters: the head's effect on treble, and less bass.
        let weighting: [Double] = [1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585,
                                   1, -2, 1, -1.99004745483398, 0.99007225036621]
        guard var left = vDSP.Biquad(coefficients: weighting, channelCount: 1, sectionCount: 2, ofType: Float.self),
              var right = vDSP.Biquad(coefficients: weighting, channelCount: 1, sectionCount: 2, ofType: Float.self) else { return nil }
        var l = [Float](repeating: 0, count: step), r = l, energies: [Float] = [], peak: Float = 0
        while true {
            var filled = 0
            while filled < step {
                let n = l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in read(a.baseAddress! + filled, b.baseAddress! + filled, step - filled) } } ?? 0
                if n == 0 { break }
                filled += n
            }
            guard filled == step else { break }
            peak = max(peak, vDSP.maximumMagnitude(l), vDSP.maximumMagnitude(r))
            energies.append(vDSP.meanSquare(left.apply(input: l)) + vDSP.meanSquare(right.apply(input: r)))
        }
        guard energies.count >= 4 else { return nil }
        let blocks = (3..<energies.count).map { (energies[$0] + energies[$0 - 1] + energies[$0 - 2] + energies[$0 - 3]) / 4 }
        func lufs(_ x: Float) -> Float { -0.691 + 10 * log10(x) }
        // Silence doesn't count, nor do passages far below the rest.
        let heard = blocks.filter { $0 > 0 && lufs($0) > -70 }
        guard !heard.isEmpty else { return nil }
        let floor = lufs(heard.reduce(0, +) / Float(heard.count)) - 10
        let main = heard.filter { lufs($0) > floor }
        return main.isEmpty ? nil : [lufs(main.reduce(0, +) / Float(main.count)), peak]
    }
}

/// Any song, louder or quieter as a whole.
final class LevelDecoder: SongDecoder {
    private let inner: any SongDecoder
    private let factor: Float
    private var voiceLeft: [Float] = [], voiceRight: [Float] = []
    private var sung = false

    init(_ inner: any SongDecoder, factor: Float) { self.inner = inner; self.factor = factor }

    func decode(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) throws -> Int {
        let n = try inner.decode(left, right, frames: frames)
        guard n > 0 else { sung = false; return n }
        var by = factor
        for side in [left, right] {
            vDSP_vsmul(side, 1, &by, side, 1, vDSP_Length(n))
            // Only a boost can go over the top; peaks are rounded off then.
            if factor > 1 { for i in 0..<n where abs(side[i]) > 0.9 { side[i] = (side[i] < 0 ? -1 : 1) * (0.9 + 0.1 * tanh((abs(side[i]) - 0.9) / 0.1)) } }
        }
        sung = false
        if let voices = inner.voices {
            if voiceLeft.count < n { voiceLeft = .init(repeating: 0, count: n); voiceRight = voiceLeft }
            vDSP_vsmul(voices.left, 1, &by, &voiceLeft, 1, vDSP_Length(n)); vDSP_vsmul(voices.right, 1, &by, &voiceRight, 1, vDSP_Length(n))
            sung = true
        }
        return n
    }
    /// They only change in `decode`, so the addresses hold until the next call.
    var voices: Voices? {
        guard sung else { return nil }
        return voiceLeft.withUnsafeBufferPointer { l in voiceRight.withUnsafeBufferPointer { r in Voices(left: l.baseAddress!, right: r.baseAddress!) } }
    }
    func seek(_ seconds: Double) -> Bool { inner.seek(seconds) }
    var duration: Double { inner.duration }
    var codec: String { inner.codec }
    var sampleRate: Int { inner.sampleRate }
    var bits: Int { inner.bits }
    var channels: Int { inner.channels }
}
