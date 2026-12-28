import Accelerate
import Foundation

/// How one song becomes the next.
enum Transition: String, CaseIterable, Identifiable, Sendable {
    case off, crossfade, auto
    var id: Self { self }
    var title: String { switch self { case .off: say("Gapless"); case .crossfade: say("Crossfade"); case .auto: say("AutoMix") } }
    var explanation: String {
        switch self {
        case .off: ""
        case .crossfade: say("Each song fades into the next. Albums stay gapless.")
        case .auto: say("Blends songs on the beat, like a DJ, and skips fade-outs. Albums stay gapless.")
        }
    }
    var symbol: String { switch self { case .off: "arrow.right.to.line"; case .crossfade: "point.topleft.down.to.point.bottomright.curvepath"; case .auto: "dial.medium" } }

    static var current: Transition { UserDefaults.standard.string(forKey: "transition").flatMap(Self.init) ?? .off }
    static var seconds: Double { UserDefaults.standard.object(forKey: "crossfadeSeconds") as? Double ?? 6 }

    /// How much of a song's end is kept back to work with.
    var reach: Double { switch self { case .off: 0; case .crossfade: Self.seconds + 4; case .auto: 60 } }
}

/// The singing in the audio that was just decoded.
struct Voices { let left: UnsafePointer<Float>, right: UnsafePointer<Float> }

/// Stereo audio in memory.
struct Clip {
    var left: [Float] = [], right: [Float] = []
    /// The singing in it, or empty.
    var voiceLeft: [Float] = [], voiceRight: [Float] = []
    var count: Int { left.count }

    mutating func append(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int, voices: Voices? = nil) {
        if let voices {
            if voiceLeft.isEmpty { voiceLeft = .init(repeating: 0, count: count); voiceRight = voiceLeft }
            voiceLeft.append(contentsOf: UnsafeBufferPointer(start: voices.left, count: n)); voiceRight.append(contentsOf: UnsafeBufferPointer(start: voices.right, count: n))
        }
        left.append(contentsOf: UnsafeBufferPointer(start: l, count: n))
        right.append(contentsOf: UnsafeBufferPointer(start: r, count: n))
    }
    mutating func removeFirst(_ n: Int) {
        let n = min(n, count)
        left.removeFirst(n); right.removeFirst(n)
        if !voiceLeft.isEmpty { voiceLeft.removeFirst(n); voiceRight.removeFirst(n) }
    }
    subscript(_ range: Range<Int>) -> Clip {
        var part = Clip(left: Array(left[range]), right: Array(right[range]))
        if !voiceLeft.isEmpty { part.voiceLeft = Array(voiceLeft[range]); part.voiceRight = Array(voiceRight[range]) }
        return part
    }
    /// With this much of the singing, for good.
    func settled(voice: Float) -> Clip {
        guard !voiceLeft.isEmpty, voice < 1 else { return Clip(left: left, right: right) }
        return Clip(left: zip(left, voiceLeft).map { $0 - $1 * (1 - voice) }, right: zip(right, voiceRight).map { $0 - $1 * (1 - voice) })
    }
}

/// A finished transition between the end of one song and the start of the next.
struct Mix {
    /// Goes out after the untouched part of the old song.
    var audio: Clip
    /// The old song plays unchanged up to here.
    var from: Int
    /// From this point in `audio` on, it counts as the new song.
    var handover: Int
    /// Where the new song is at certain points of `audio` (both in frames), starting with the handover.
    var clock: [(frame: Int, position: Double)]
    /// Where the new song continues.
    var resume: Int
    /// For the log.
    var kind: String
}

enum Mixer {
    private static let rate = Double(AudioPlayer.rate)

    /// Nil when there's nothing sensible to do; the songs then just follow each other.
    static func join(_ old: Clip, _ new: Clip, _ kind: Transition, voice: Float = 1) -> Mix? {
        let old = old.settled(voice: voice), new = new.settled(voice: voice)
        guard old.count > Int(rate * 2), new.count > Int(rate * 4) else { return nil }
        let a = Ear(old), b = Ear(new)
        guard a.typical > 0.0005, b.typical > 0.0005 else { return nil }
        var start = b.firstSound
        let end = a.last(above: 0.02, seconds: 0.05)
        guard end > Int(rate * 2), new.count - start > Int(rate * 4) else { return nil }
        guard kind == .auto else { return crossfade(old, new, end: end, start: start, seconds: Transition.seconds) }
        // Where the song itself is over and only fades or rings out.
        let over = min(max(a.last(above: 0.5, seconds: 0.8), end - Int(rate * 25), Int(rate * 2)), end)
        // A fade-out isn't waited for: the next song takes over where it begins. Nor is a fade-in.
        let fading = a.fadeOut(until: end), body = min(over, max(fading ?? over, Int(rate * 4)))
        start = b.fadeIn(from: start) ?? start
        let beatA = a.beats(max(0, body - Int(rate * 45))..<body), beatB = b.beats(start..<min(new.count, start + Int(rate * 40)))
        let ranges = (max(0, body - Int(rate * 45))..<body, start..<min(new.count, start + Int(rate * 40)))
        if let pair = common(a, b, beatA, beatB, ranges), let mix = beatmatch(a, b, pair.0, pair.1, body: body, start: start, fading: fading) { return mix }
        return dissolve(a, b, beatA, beatB, body: body, end: end, start: start, fading: fading) ?? segue(a, b, beatA, beatB, body: body, end: end, start: start, fading: fading)
    }

    /// From the middle of a song into another one, starting with the next bar after `earliest`.
    static func now(_ old: Clip, _ new: Clip, earliest: Int, voice: Float = 1) -> Mix? {
        let old = old.settled(voice: voice), new = new.settled(voice: voice)
        guard old.count > Int(rate), earliest < old.count, new.count > Int(rate * 4) else { return nil }
        let a = Ear(old), b = Ear(new)
        var start = b.firstSound
        guard new.count - start > Int(rate * 4) else { return nil }
        start = b.fadeIn(from: start) ?? start
        let reach = Int(rate * 30), low = max(0, earliest - reach)
        if old.count > Int(rate * 2), a.typical > 0.0005, b.typical > 0.0005 {
            let beatA = a.beats(low..<old.count), beatB = b.beats(start..<min(new.count, start + reach))
            if let pair = common(a, b, beatA, beatB, (low..<old.count, start..<min(new.count, start + reach))), let mix = beatmatch(a, b, pair.0, pair.1, body: earliest, start: start, fading: nil, earliest: Double(earliest)) { return mix }
            if let mix = dissolve(a, b, beatA, beatB, body: earliest, end: old.count, start: start, fading: nil, earliest: Double(earliest)) { return mix }
            if let mix = segue(a, b, beatA, beatB, body: earliest, end: old.count, start: start, fading: nil, earliest: Double(earliest)) { return mix }
        }
        return crossfade(old, new, end: min(earliest + Int(rate * 5), old.count), start: start, seconds: 5)
    }

    /// The pulses of two songs, read so that they're as close to each other as possible.
    private static func common(_ a: Ear, _ b: Ear, _ beatA: Beats?, _ beatB: Beats?, _ ranges: (Range<Int>, Range<Int>)) -> (Beats, Beats)? {
        guard let beatA, let beatB else { return nil }
        func apart(_ x: Beats, _ y: Beats) -> Double { [1.0, 2, 0.5].map { abs(log(y.period * $0 / x.period)) }.min()! }
        guard apart(beatA, beatB) > 0.1 else { return (beatA, beatB) }
        var best = (beatA, beatB)
        if let other = b.beats(ranges.1, near: beatA), other.isSolid, apart(beatA, other) < apart(best.0, best.1) - 0.02 { best = (beatA, other) }
        if let other = a.beats(ranges.0, near: beatB), other.isSolid, apart(other, beatB) < apart(best.0, best.1) - 0.02 { best = (other, beatB) }
        return best
    }

    // MARK: Ways to mix

    static func crossfade(_ old: Clip, _ new: Clip, end: Int, start: Int, seconds: Double) -> Mix? {
        let length = min(Int(seconds * rate), end, new.count - start)
        guard length > Int(rate / 2) else { return nil }
        let from = end - length
        var out = Clip(left: .init(repeating: 0, count: length), right: .init(repeating: 0, count: length))
        for i in 0..<length {
            let u = Float(i) / Float(length) * .pi / 2
            let a = cos(u), b = sin(u)
            out.left[i] = limit(old.left[from + i] * a + new.left[start + i] * b)
            out.right[i] = limit(old.right[from + i] * a + new.right[start + i] * b)
        }
        return Mix(audio: out, from: from, handover: length / 2, clock: [(length / 2, Double(start + length / 2))], resume: start + length, kind: "crossfade")
    }

    /// Without a common beat the songs shouldn't run over each other for long, but the music never stops in between either.
    /// The new one comes in under the last seconds of the old one, before a fade-out gets going, and on the beat if there is one.
    private static func segue(_ a: Ear, _ b: Ear, _ beatA: Beats?, _ beatB: Beats?, body: Int, end: Int, start: Int, fading: Int?, earliest: Double? = nil) -> Mix? {
        let step = 0.05 * rate, gain = matched(a, b)
        // How long the new song takes to be there.
        var arrival = 0.0
        while arrival < rate * 8, b.level(Double(start) + arrival, Double(start) + arrival + rate * 0.4) < 0.6 { arrival += step }
        let fade = min(max(arrival + rate * 5, rate * (earliest == nil ? 10 : 8)), rate * 14)

        // Places where the new song could start, in the old one's time.
        var places: [Double] = []
        if let beatA, beatA.isSolid {
            let lead = beatB.map { $0.isSolid && $0.downbeat - Double(start) < $0.period * 4 ? $0.downbeat - Double(start) : 0 } ?? 0
            var at = beatA.downbeat + floor((Double(body) - rate * 8 - beatA.downbeat) / beatA.period / 4) * beatA.period * 4 - lead
            while at < Double(end) + rate * 0.3 { if at > rate { places.append(at) }; at += beatA.period * 4 }
        }
        places += stride(from: max(rate, Double(body) - rate * 8), to: Double(end) + 1, by: step * 2)
        if let earliest {
            let bar = beatA.flatMap { $0.isSolid ? $0.period * 4 : nil }
            let next = bar.map { bar in beatA!.downbeat + ceil((earliest - beatA!.downbeat) / bar) * bar } ?? earliest
            places = [next < Double(end) - rate * 3 ? next : earliest]
        }
        func cost(_ at: Double) -> Float {
            var sum: Float = 0, together = 0
            for k in 0..<320 { // sixteen seconds from one second before
                let t = at - rate + Double(k) * step
                guard t < Double(a.clip.count) + rate * 6 else { break }
                let gone = t > at ? cos(Float(min((t - at) / fade, 1)) * .pi / 2) : 1
                let x = t < Double(end) ? min(a.level(t, t + step * 4), 1.2) * gone : 0
                let y = t >= at ? min(b.level(Double(start) + t - at, Double(start) + t - at + step * 4), 1.2) : 0
                let both = (x * x + y * y).squareRoot()
                if both < 0.5 { sum += (0.5 - both) * 3.6 } // a hole
                sum += min(x, y) * 0.1 // both at once
                if min(x, y) > 0.2 { together += 1 }
            }
            // Too short to sound like one mix.
            sum += max(0, 5 - Float(together) / 20) * 6
            // Music that's never heard.
            let lost = max(0, Double(body) - at - fade * 0.5) / rate
            return sum + Float(lost) * 0.8
        }
        let onBeat = beatA?.isSolid == true
        var best = (cost: Float.infinity, at: 0.0)
        for (i, at) in places.enumerated() {
            // Off the beat only where the old song has stopped marking it.
            let loose = onBeat && i >= 0 && at < Double(body) - rate * 0.1 && (at - places[0]).truncatingRemainder(dividingBy: beatA!.period * 4) > 1 ? Float(5) : 0
            let here = cost(at) + loose
            if here < best.cost { best = (here, at) }
        }
        guard best.cost < .infinity else { return nil }
        let from = min(Int(best.at), end), overlap = min(Int(fade), max(end - from, 0))
        let total = min(max(overlap, Int(rate * 8)), b.clip.count - start - 1)
        guard total > overlap else { return nil }
        let A = Bands(a.clip, from, overlap), B = Bands(b.clip, start, min(overlap, total)), lift = held(a, from: from, count: overlap, fading: fading)
        var out = Clip(left: .init(repeating: 0, count: total), right: .init(repeating: 0, count: total))
        var plain = [Float](repeating: 0, count: total), wanted = plain
        let size = Float(max(overlap, 1)), ramp = Float(rate * 0.004)
        // Two rhythms that don't fit: the old song loses its drums first, bass and treble, and drifts away with what's in the middle.
        // The new one comes up from there, its bass once the other is gone. A quiet start is left alone.
        let modest = arrival < rate && overlap > Int(rate * 2)
        for i in 0..<total {
            let t = Float(i), x = min(t / size, 1), own = pow(gain, 1 - smooth(t / Float(total))) * min(t / ramp, 1)
            var l: Float = 0, r: Float = 0, was: Float = 0
            if i < overlap {
                let up = lift(i), bass = fall(x, from: 0.05, over: 0.35) * up, mid = fall(x, from: 0.15, over: 0.85) * up, high = fall(x, from: 0.05, over: 0.6) * up
                l = A.low.left[i] * bass + A.mid.left[i] * mid + A.high.left[i] * high
                r = A.low.right[i] * bass + A.mid.right[i] * mid + A.high.right[i] * high
                was = abs(a.clip.left[from + i] + a.clip.right[from + i]) * up
                let low = modest ? rise(x, from: 0.25, over: 0.3) : 1, middle = modest ? rise(x, from: -0.02, over: 0.6) : 1, top = modest ? rise(x, from: 0.1, over: 0.5) : 1
                l += (B.low.left[i] * low + B.mid.left[i] * middle + B.high.left[i] * top) * own
                r += (B.low.right[i] * low + B.mid.right[i] * middle + B.high.right[i] * top) * own
            } else { l = b.clip.left[start + i] * own; r = b.clip.right[start + i] * own }
            out.left[i] = l; out.right[i] = r
            let will = abs(b.clip.left[start + i] + b.clip.right[start + i]) * own, s = smooth(x)
            plain[i] = (l + r) * (l + r); wanted[i] = was * was * (1 - s) + will * will * s
        }
        even(&out, is: plain, wanted: wanted, from: 0, to: overlap)
        let handover = min(Int(max(arrival, Double(overlap) * 0.4)), overlap * 2 / 3)
        return Mix(audio: out, from: from, handover: handover, clock: [(handover, Double(start + handover))], resume: start + total,
                   kind: String(format: "segue, %.1f s overlap%@, level %+.1f dB", Double(overlap) / rate, onBeat && best.at < Double(body) ? " on the beat" : "", 20 * log10(gain)))
    }

    /// Turns the old song up against its own fade-out while the new one comes in, up to twice as loud.
    static func held(_ a: Ear, from: Int, count: Int, fading: Int?) -> (Int) -> Float {
        guard let fading, from + count > fading else { return { _ in 1 } }
        let step = Int(rate / 4), begin = Double(min(max(fading, Int(rate * 2)), from + count))
        let full = max(a.level(begin - rate * 2, begin), 0.4)
        var ups: [Float] = []
        for k in 0...(count / step + 1) {
            let at = Double(from + k * step), level = a.level(at - rate, at + rate)
            ups.append(at < begin ? 1 : min(max(full / max(level, 0.01), ups.last ?? 1), 2))
        }
        return { i in let x = Float(i) / Float(step), k = min(Int(x), ups.count - 2); return ups[k] + (ups[k + 1] - ups[k]) * (x - Float(k)) }
    }

    /// The new song starts about as loud as the old one was and then eases to its own level.
    static func matched(_ a: Ear, _ b: Ear) -> Float { min(max(a.typical / b.typical, 0.56), 1.25) }

    static func clock(_ places: [(frame: Int, position: Double)], from: Int, count: Int) -> [(frame: Int, position: Double)] {
        guard let first = places.last(where: { $0.frame <= from }) else { return places }
        return [(from, first.position + Double(from - first.frame))] + places.filter { $0.frame > from && $0.frame < count }
    }

    // MARK: Bits and pieces

    static func smooth(_ x: Float) -> Float { x * x * (3 - 2 * x) }
    static func rise(_ t: Float, from: Float, over: Float) -> Float { sin(min(max((t - from) / over, 0), 1) * .pi / 2) }
    static func fall(_ t: Float, from: Float, over: Float) -> Float { cos(min(max((t - from) / over, 0), 1) * .pi / 2) }

    /// Leaves normal levels alone and rounds off what two songs at once can add up to.
    static func limit(_ x: Float) -> Float {
        let size = abs(x)
        guard size > 0.85 else { return x }
        return (x < 0 ? -1 : 1) * (0.85 + 0.15 * tanh((size - 0.85) / 0.15))
    }

    /// Bass, middle and treble of a stretch; together exactly the original.
    struct Bands {
        var low: Clip, mid: Clip, high: Clip
        init(_ clip: Clip, _ from: Int, _ count: Int) {
            let room = 4800, a = max(0, from - room), b = min(clip.count, from + count + room)
            func split(_ x: [Float]) -> ([Float], [Float], [Float]) {
                let piece = Array(x[a..<b]), lows = Self.below(170, piece), rest = Self.below(2600, piece)
                var l = [Float](repeating: 0, count: count), m = l, h = l
                for i in 0..<count where from + i < clip.count { let k = from - a + i; l[i] = lows[k]; m[i] = rest[k] - lows[k]; h[i] = piece[k] - rest[k] }
                return (l, m, h)
            }
            let (ll, lm, lh) = split(clip.left), (rl, rm, rh) = split(clip.right)
            low = Clip(left: ll, right: rl); mid = Clip(left: lm, right: rm); high = Clip(left: lh, right: rh)
        }
        /// Forwards and backwards, so nothing shifts in time.
        private static func below(_ edge: Double, _ x: [Float]) -> [Float] {
            let w = 2 * Double.pi * edge / rate, alpha = sin(w) / 2.0.squareRoot(), c = cos(w), a0 = 1 + alpha
            let b0 = Float((1 - c) / 2 / a0), b1 = Float((1 - c) / a0), a1 = Float(-2 * c / a0), a2 = Float((1 - alpha) / a0)
            var y = x
            func pass(_ order: StrideTo<Int>) {
                var z1: Float = 0, z2: Float = 0
                for i in order { let v = y[i], o = b0 * v + z1; z1 = b1 * v - a1 * o + z2; z2 = b0 * v - a2 * o; y[i] = o }
            }
            pass(stride(from: 0, to: y.count, by: 1)); pass(stride(from: y.count - 1, to: -1, by: -1))
            return y
        }
    }
}

/// Reads a song from where a mix left off.
final class SongReader {
    private let decoder: any SongDecoder
    private var held = Clip()
    /// Read position in `held`.
    private var at = 0
    private var voices: Clip?
    /// Frames of the song that went out or were dropped, including what the mix used.
    private(set) var position = 0.0

    init(_ decoder: any SongDecoder) { self.decoder = decoder }
    init(_ decoder: any SongDecoder, head: Clip, mix: Mix) { self.decoder = decoder; held = head; at = mix.resume; position = Double(at) }

    /// Passes the singing that belongs to the last read along.
    func withVoices<T>(_ use: (Voices?) throws -> T) rethrows -> T {
        guard let voices else { return try use(decoder.voices) }
        guard !voices.voiceLeft.isEmpty else { return try use(nil) }
        return try voices.voiceLeft.withUnsafeBufferPointer { l in try voices.voiceRight.withUnsafeBufferPointer { r in try use(Voices(left: l.baseAddress!, right: r.baseAddress!)) } }
    }

    func read(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) throws -> Int {
        var n = min(frames, held.count - at)
        if n > 0 {
            let part = held[at..<(at + n)]
            for i in 0..<n { left[i] = part.left[i]; right[i] = part.right[i] }
            voices = part
            at += n
            if at >= held.count { held = Clip(); at = 0 }
        } else {
            voices = nil
            n = try decoder.decode(left, right, frames: frames)
        }
        position += Double(n)
        return n
    }
}

/// Anything that hands out a song's audio.
protocol SongDecoder: AnyObject {
    /// Frames written; 0 at the end.
    func decode(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) throws -> Int
    /// The singing in what was decoded last, if it's known. Valid until the next call.
    var voices: Voices? { get }
    func seek(_ seconds: Double) -> Bool
    var duration: Double { get }
    var codec: String { get }
    var sampleRate: Int { get }
    var bits: Int { get }
    var channels: Int { get }
}
extension AudioDecoder: SongDecoder { var voices: Voices? { nil } }
