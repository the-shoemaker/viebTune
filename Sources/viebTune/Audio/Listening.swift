import Accelerate
import Foundation

/// Where the beats are.
struct Beats {
    /// Frames.
    var period: Double
    /// Where each beat is, from the first beat of a bar on.
    var times: [Double]
    var downbeat: Double { times[0] }
    /// How much the beats stand out (1 = not at all).
    var strength: Double
    /// The same tempo and position from start to end. Otherwise every beat was followed on its own.
    var steady: Bool
    /// How far the beats are from an even pace, in seconds.
    var wobble: Double
    /// How hard each beat of the bar hits: bass, middle, treble.
    var pattern: [[Float]]
    var bpm: Double { 60 * Double(AudioPlayer.rate) / period }
    /// Good enough to lay another song on top.
    var isSolid: Bool { steady ? strength > 1.7 : strength > 2.1 && wobble < 0.03 }

    /// The place of any beat, also between them and outside of what was heard.
    func at(_ beat: Double) -> Double {
        let last = Double(times.count - 1)
        if beat <= 0 { return times[0] + beat * edge(times.prefix(17)) }
        if beat >= last { return times[times.count - 1] + (beat - last) * edge(times.suffix(17)) }
        let k = Int(beat)
        return times[k] + (times[k + 1] - times[k]) * (beat - Double(k))
    }
    private func edge(_ part: ArraySlice<Double>) -> Double { steady ? period : (part.last! - part.first!) / Double(part.count - 1) }
    func index(of frame: Double) -> Double {
        if frame <= times[0] { return (frame - times[0]) / edge(times.prefix(17)) }
        if frame >= times.last! { return Double(times.count - 1) + (frame - times.last!) / edge(times.suffix(17)) }
        let k = times.lastIndex { $0 <= frame }!
        return Double(k) + (frame - times[k]) / (times[k + 1] - times[k])
    }
}

/// Listens to a piece of a song: how loud, which beat, which notes.
struct Ear {
    static let rate = Double(AudioPlayer.rate)
    /// 5 ms.
    static let hop = 240

    let clip: Clip
    /// Energy of each hop in three bands.
    private(set) var low: [Float], mid: [Float], high: [Float]
    /// How loud the song usually is in this piece.
    private(set) var typical: Float = 0

    init(_ clip: Clip) {
        self.clip = clip
        let count = clip.count / Self.hop
        low = .init(repeating: 0, count: count); mid = low; high = low
        var l1: Float = 0, l2: Float = 0, m1: Float = 0, m2: Float = 0
        let kl: Float = 1 - exp(-2 * .pi * 150 / Float(Self.rate)), km: Float = 1 - exp(-2 * .pi * 2500 / Float(Self.rate))
        for h in 0..<count {
            var e0: Float = 0, e1: Float = 0, e2: Float = 0
            for i in (h * Self.hop)..<((h + 1) * Self.hop) {
                let x = (clip.left[i] + clip.right[i]) / 2
                l1 += kl * (x - l1); l2 += kl * (l1 - l2)
                m1 += km * (x - m1); m2 += km * (m1 - m2)
                let m = m2 - l2, t = x - m2
                e0 += l2 * l2; e1 += m * m; e2 += t * t
            }
            low[h] = e0 / Float(Self.hop); mid[h] = e1 / Float(Self.hop); high[h] = e2 / Float(Self.hop)
        }
        let levels = stride(from: 0, to: max(count - 80, 1), by: 40).map { level(hops: $0..<min($0 + 80, count)) }.sorted()
        typical = levels.isEmpty ? 0 : levels[levels.count * 7 / 10]
    }

    /// Bass counts less, as it does to the ear.
    private func level(hops: Range<Int>) -> Float {
        guard !hops.isEmpty else { return 0 }
        var sum: Float = 0
        for h in hops { sum += 0.35 * low[h] + mid[h] + 1.4 * high[h] }
        return (sum / Float(hops.count)).squareRoot()
    }
    private func hops(_ from: Double, _ to: Double) -> Range<Int> {
        let a = min(max(Int(from) / Self.hop, 0), low.count)
        return a..<min(max(Int(to) / Self.hop, a), low.count)
    }
    /// Loudness between two frames, compared with the usual.
    func level(_ from: Double, _ to: Double) -> Float { typical > 0 ? level(hops: hops(from, to)) / typical : 0 }
    func bass(_ from: Double, _ to: Double) -> Float {
        let hops = hops(from, to)
        return hops.isEmpty ? 0 : (low[hops].reduce(0, +) / Float(hops.count)).squareRoot()
    }

    // MARK: Start and end

    /// The last moment that's louder than this share of the usual, looking at `seconds` at a time.
    func last(above share: Float, seconds: Double) -> Int {
        let size = max(1, Int(seconds * Self.rate) / Self.hop), floor = max(share * typical, 0.0006)
        var at = low.count
        while at >= size { if level(hops: (at - size)..<at) > floor { return min(at * Self.hop, clip.count) }; at -= max(1, size / 4) }
        return 0
    }
    /// Where a fade-out begins, if the song ends with one: from there on it only gets quieter. Nil for a quiet ending that stays as loud as it is.
    func fadeOut(until end: Int) -> Int? {
        let full = last(above: 0.8, seconds: 2)
        guard full > 0, Double(end - full) > Self.rate * 3 else { return nil }
        let from = Double(full), third = Double(end - full) / 3
        let parts = (0..<3).map { level(from + Double($0) * third, from + Double($0 + 1) * third) }
        return parts[0] > parts[1] * 1.15 && parts[1] > parts[2] * 1.15 ? full : nil
    }
    /// Where a song that fades in is really there, if it does within the first 20 seconds.
    func fadeIn(from start: Int) -> Int? {
        let step = Self.rate / 4, from = Double(start)
        guard let k = (0..<80).first(where: { level(from + Double($0) * step, from + Double($0) * step + Self.rate) > 0.45 }), k >= 8 else { return nil }
        let third = Double(k) * step / 3, parts = (0..<3).map { level(from + Double($0) * third, from + Double($0 + 1) * third) }
        return parts[2] > parts[1] * 1.15 && parts[1] > parts[0] * 1.15 ? start + Int(Double(k) * step) : nil
    }
    var firstSound: Int {
        let floor = max(typical * 0.02, 0.0006)
        for h in stride(from: 0, to: low.count - 4, by: 2) where level(hops: h..<(h + 4)) > floor { return max(0, h - 4) * Self.hop }
        return 0
    }

    // MARK: Beat

    private func onsets(_ band: ArraySlice<Float>) -> [Float] {
        let logs = band.map { log(1e-5 + $0) }
        var rise = [Float](repeating: 0, count: logs.count)
        for i in 3..<logs.count { rise[i] = max(0, logs[i] - logs[i - 3]) }
        let mean = rise.reduce(0, +) / Float(rise.count)
        return mean > 0 ? rise.map { $0 / mean } : rise
    }

    /// Onsets of all bands together, without the slow ups and downs.
    func pulse(_ range: Range<Int>) -> [Float] {
        let hops = hops(Double(range.lowerBound), Double(range.upperBound)), count = hops.count
        guard count > 8 else { return [] }
        let l = onsets(low[hops]), m = onsets(mid[hops]), h = onsets(high[hops])
        var env = (0..<count).map { l[$0] + 0.8 * m[$0] + 0.8 * h[$0] }
        var sums = [Float](repeating: 0, count: count + 1)
        for i in 0..<count { sums[i + 1] = sums[i] + env[i] }
        env = (0..<count).map { i in let a = max(0, i - 60), b = min(count, i + 60); return max(0, env[i] - (sums[b] - sums[a]) / Float(b - a)) }
        // Blurred a little, so beats needn't hit to the millisecond.
        return (0..<count).map { i in (env[max(0, i - 1)] + 2 * env[i] + env[min(count - 1, i + 1)]) / 4 }
    }

    /// Music often has several pulses at once, like three against two. `near` is another song's: if this one has something close to it, that's taken.
    func beats(_ range: Range<Int>, near other: Beats? = nil) -> Beats? {
        let env = pulse(range), count = env.count
        guard count > 200 * 8 else { return nil } // at least eight seconds
        let average = env.reduce(0, +) / Float(count)
        guard average > 0 else { return nil }

        let longest = min(200 * 4, count / 2)
        var auto = [Float](repeating: 0, count: longest + 2)
        for lag in 40..<(longest + 2) {
            var sum: Float = 0
            env.withUnsafeBufferPointer { vDSP_dotpr($0.baseAddress!, 1, $0.baseAddress! + lag, 1, &sum, vDSP_Length(count - lag)) }
            auto[lag] = sum / Float(count - lag)
        }
        func at(_ lag: Double) -> Float { let i = Int(lag), f = Float(lag - Double(i)); return i + 1 < auto.count ? auto[i] * (1 - f) + auto[i + 1] * f : 0 }
        var best = (score: -Float.infinity, period: 0.0), close = best
        for bpm in stride(from: 70.0, through: 175, by: 0.5) {
            let period = 200 * 60 / bpm, octaves = log2(bpm / 118)
            let score = (at(period) + at(period * 2) + 0.5 * at(period * 3) + at(period * 4)) * Float(exp(-octaves * octaves * 0.9))
            if score > best.score { best = (score, period) }
            if let other, score > close.score, [1.0, 2, 0.5].contains(where: { abs(log(period * Double(Self.hop) * $0 / other.period)) < 0.13 }) { close = (score, period) }
        }
        // A real pulse, not the slope of another one.
        if close.score > best.score * 0.72, let lag = (Int(close.period * 0.97)...Int(close.period * 1.03) + 1).max(by: { at(Double($0)) < at(Double($1)) }),
           at(Double(lag)) > at(Double(lag) * 0.93), at(Double(lag)) > at(Double(lag) * 1.07) { best = (close.score, Double(lag)) }
        // Lay a grid over a stretch and find the spacing and position that hit the most.
        func comb(_ part: Range<Int>, _ period: Double, _ phase: Double) -> Float {
            var sum: Float = 0, n: Float = 0, x = Double(part.lowerBound) + phase
            while x < Double(part.upperBound - 1) { let i = Int(x), f = Float(x - Double(i)); sum += env[i] * (1 - f) + env[i + 1] * f; n += 1; x += period }
            return n > 0 ? sum / n : 0
        }
        var grid = (score: -Float.infinity, period: best.period, phase: 0.0)
        for step in -40...40 {
            let period = best.period * (1 + Double(step) * 0.0005)
            for phase in stride(from: 0, to: period, by: 1.0) {
                let score = comb(0..<count, period, phase)
                if score > grid.score { grid = (score, period, phase) }
            }
        }
        // Over half a minute, the smallest error in the spacing adds up.
        let rough = grid
        for step in -8...8 {
            let period = rough.period * (1 + Double(step) * 0.00008)
            for phase in stride(from: rough.phase - 4, through: rough.phase + 4, by: 0.5) where phase >= 0 {
                let score = comb(0..<count, period, phase)
                if score > grid.score { grid = (score, period, phase) }
            }
        }
        // Players speed up and slow down, machines don't: every part must sit on the same grid.
        var steady = true
        for k in 0..<3 {
            let part = (count * k / 3)..<(count * (k + 1) / 3)
            var here = (score: -Float.infinity, phase: 0.0)
            for phase in stride(from: 0, to: grid.period, by: 1.0) { let s = comb(part, grid.period, phase); if s > here.score { here = (s, phase) } }
            var off = (Double(part.lowerBound) + here.phase - grid.phase).truncatingRemainder(dividingBy: grid.period)
            if off < 0 { off += grid.period }
            off = min(off, grid.period - off)
            if off > 5 || here.score < average * 1.35 { steady = false } // 25 ms
        }
        var places = stride(from: grid.phase, to: Double(count - 1), by: grid.period).map { $0 }, strength = Double(grid.score / average), wobble = 0.0
        if !steady, let followed = Self.follow(env, period: best.period) {
            (places, wobble) = followed
            strength = Double(places.map { p -> Float in let i = min(max(Int(p.rounded()), 1), count - 2); return max(env[i - 1], env[i], env[i + 1]) }.reduce(0, +) / Float(places.count) / average)
        }

        // Which beat is the one: the bass hits, the harmony changes, and the snare doesn't.
        let hops = hops(Double(range.lowerBound), Double(range.upperBound))
        let l = onsets(low[hops]), m = onsets(mid[hops]), h = onsets(high[hops])
        let total = places.count / 4 * 4
        guard total >= 8 else { return nil }
        var pattern = [[Float]](repeating: [0, 0, 0], count: 4), change = [Float](repeating: 0, count: 4)
        var before: [Float]?
        let fourier = Notes()
        for n in 0..<total {
            let i = min(max(Int(places[n]), 0), count - 1), near = max(0, i - 3)...min(count - 1, i + 3)
            pattern[n % 4][0] += l[near].max()!; pattern[n % 4][1] += m[near].max()!; pattern[n % 4][2] += h[near].max()!
            let notes = fourier.of(clip, at: range.lowerBound + i * Self.hop + 1200)
            if let before { change[n % 4] += 1 - Notes.likeness(before, notes) }
            before = notes
        }
        func share(_ x: [Float]) -> [Float] { let sum = x.reduce(0, +); return sum > 0 ? x.map { $0 / sum } : x }
        let bass = share(pattern.map { $0[0] }), snare = share(pattern.map { $0[1] + $0[2] }), harmony = share(change)
        let one = (0..<4).max { a, b in
            func score(_ k: Int) -> Float { bass[k] + 1.2 * harmony[k] - 0.5 * snare[k] + 0.3 * bass[(k + 2) % 4] }
            return score(a) < score(b)
        }!
        let turned = (0..<4).map { pattern[($0 + one) % 4] }
        let times = places.dropFirst(one).map { Double(range.lowerBound) + ($0 - 1) * Double(Self.hop) }
        let period = steady ? grid.period * Double(Self.hop) : (times.last! - times[0]) / Double(times.count - 1)
        return Beats(period: period, times: times, strength: strength, steady: steady, wobble: wobble, pattern: turned)
    }

    /// Finds the beats one after the other: each as strong as possible and about one step after the last. For music played by people.
    /// Returns them evened out a little, and how uneven they were in seconds.
    private static func follow(_ env: [Float], period: Double) -> (places: [Double], wobble: Double)? {
        let count = env.count, mean = env.reduce(0, +) / Float(count)
        let spread = (env.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(count)).squareRoot()
        guard spread > 0 else { return nil }
        let low = Int(period * 0.6), high = Int(period * 1.6)
        guard low > 4, count > high * 8 else { return nil }
        let cost = (low...high).map { lag -> Float in let x = log(Double(lag) / period); return Float(400 * x * x) }
        var total = env.map { $0 / spread }, before = [Int](repeating: -1, count: count)
        for i in low..<count {
            var best = (score: Float(0), at: -1)
            for lag in low...min(high, i) { let s = total[i - lag] - cost[lag - low]; if s > best.score { best = (s, i - lag) } }
            total[i] += best.score; before[i] = best.at
        }
        var at = ((count - Int(period * 1.2))..<count).max { total[$0] < total[$1] }!, all: [Int] = []
        while at >= 0 { all.append(at); at = before[at] }
        all.reverse()
        // The strongest beats hardly reach into a quiet start.
        guard all.count >= 12 else { return nil }
        let raw = all.map(Double.init)
        var off = 0.0
        let even = raw.indices.map { k -> Double in
            let r = max(0, k - 4)...min(raw.count - 1, k + 4), n = Double(r.count)
            let mx = r.reduce(0.0) { $0 + Double($1) } / n, my = r.reduce(0.0) { $0 + raw[$1] } / n
            var xy = 0.0, xx = 0.0
            for i in r { xy += (Double(i) - mx) * (raw[i] - my); xx += (Double(i) - mx) * (Double(i) - mx) }
            let y = my + xy / xx * (Double(k) - mx)
            off += (raw[k] - y) * (raw[k] - y)
            return y
        }
        return (even, (off / Double(raw.count)).squareRoot() / 200)
    }

    /// The notes heard in this stretch, for comparing with another song's.
    func notes(_ range: Range<Int>) -> [Float] {
        let fourier = Notes()
        var all = [Float](repeating: 0, count: 12)
        for at in stride(from: range.lowerBound, to: range.upperBound - Notes.size, by: Notes.size) { for (i, x) in fourier.of(clip, at: at).enumerated() { all[i] += x } }
        return all
    }
}

/// How much of each of the twelve notes is in a short moment.
final class Notes {
    static let size = 16384
    private let setup = vDSP_create_fftsetup(14, FFTRadix(kFFTRadix2))!
    private let window: [Float] = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
    private let places: [(bin: Int, note: Int)]

    init() {
        let width = Double(AudioPlayer.rate) / Double(Self.size)
        places = (Int(130 / width)...Int(2000 / width)).map { bin in
            let note = 12 * log2(Double(bin) * width / 440)
            return (bin, ((Int(note.rounded()) % 12) + 12) % 12)
        }
    }
    deinit { vDSP_destroy_fftsetup(setup) }

    func of(_ clip: Clip, at: Int) -> [Float] {
        var notes = [Float](repeating: 0, count: 12)
        guard at >= 0, at + Self.size <= clip.count else { return notes }
        var x = [Float](repeating: 0, count: Self.size)
        for i in 0..<Self.size { x[i] = (clip.left[at + i] + clip.right[at + i]) * window[i] }
        var re = [Float](repeating: 0, count: Self.size / 2), im = re, size = re
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
            var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
            x.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(Self.size / 2)) }
            vDSP_fft_zrip(setup, &split, 1, 14, FFTDirection(FFT_FORWARD))
            vDSP_zvabs(&split, 1, &size, 1, vDSP_Length(Self.size / 2))
        } }
        for (bin, note) in places { notes[note] += size[bin].squareRoot() }
        return notes
    }

    /// 1: the same notes. Around 0 or below: they rub against each other.
    static func likeness(_ a: [Float], _ b: [Float]) -> Float {
        let ma = a.reduce(0, +) / 12, mb = b.reduce(0, +) / 12
        var ab: Float = 0, aa: Float = 0, bb: Float = 0
        for i in 0..<12 { let x = a[i] - ma, y = b[i] - mb; ab += x * y; aa += x * x; bb += y * y }
        return aa > 0 && bb > 0 ? ab / (aa * bb).squareRoot() : 1
    }
}
