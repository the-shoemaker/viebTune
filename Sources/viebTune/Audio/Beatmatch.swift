import Accelerate
import Foundation

/// Two songs on one beat. The tempo slides from the old song's to the new one's, so slowly that nobody notices: it begins before the new song is
/// heard, and once the old one is gone the new one is at its own speed.
extension Mixer {
    private static var rate: Double { Double(AudioPlayer.rate) }

    /// How fast the beat may change at most, per beat. About one percent in every bar.
    private static let gentle = 0.0028
    /// Further apart than this, songs sound wrong when pulled together.
    private static let furthest = log(1.17)

    /// For the development checks: why two songs weren't put on one beat.
    nonisolated(unsafe) static var why = ""

    static func beatmatch(_ a: Ear, _ b: Ear, _ beatA: Beats, _ beatB: Beats, body: Int, start: Int, fading: Int?, earliest: Double? = nil) -> Mix? {
        guard beatA.isSolid, beatB.isSolid else { why = "1"; return nil }
        // Half and double time fit as well.
        let factor = [1.0, 2, 0.5].min { abs(log(beatB.period * $0 / beatA.period)) < abs(log(beatB.period * $1 / beatA.period)) }!
        let apart = log(beatB.period * factor / beatA.period)
        guard abs(apart) < furthest else { why = "2"; return nil }
        let bar = beatA.period * 4, barB = beatB.period * 4 * factor

        // Kick on kick and snare on snare, even where it's unclear which beat is the one.
        var entry = 0
        if factor == 1 {
            func fit(_ shift: Int) -> Float {
                var x: [Float] = [], y: [Float] = []
                for band in 0..<3 {
                    let p = (0..<4).map { beatA.pattern[$0][band] }, q = (0..<4).map { beatB.pattern[($0 + shift) % 4][band] }
                    let mp = p.reduce(0, +) / 4, mq = q.reduce(0, +) / 4
                    x += p.map { $0 / max(mp, 0.001) - 1 }; y += q.map { $0 / max(mq, 0.001) - 1 }
                }
                let xy = zip(x, y).map(*).reduce(0, +), xx = x.map { $0 * $0 }.reduce(0, +), yy = y.map { $0 * $0 }.reduce(0, +)
                return xx * yy > 0 ? xy / (xx * yy).squareRoot() : 0
            }
            let best = (0..<4).max { fit($0) < fit($1) }!
            if fit(best) > fit(0) + 0.35 { entry += best }
        }
        let wide = Int(4 * factor) > 0 ? Int(4 * factor) : 2
        while beatB.at(Double(entry - wide)) >= Double(start) - barB * 0.05 { entry -= wide }
        while beatB.at(Double(entry)) < 0 { entry += wide }

        // How the new song begins.
        let bars = (0..<24).map { k -> (level: Float, bass: Float)? in
            let from = beatB.at(Double(entry + k * wide)), to = beatB.at(Double(entry + (k + 1) * wide))
            return to < Double(b.clip.count) ? (b.level(from, to), b.bass(from, to)) : nil
        }.compactMap { $0 }
        guard bars.count >= 6 else { why = "3"; return nil }
        let alike = Notes.likeness(a.notes(max(0, body - Int(rate * 12))..<body), b.notes(Int(beatB.at(Double(entry)))..<min(b.clip.count, Int(beatB.at(Double(entry)) + rate * 12))))

        // How long both play: about twenty seconds, and in whole parts of a song.
        let common = (bar * barB).squareRoot(), seconds = earliest == nil ? 22.0 : 15
        var length = [16, 12, 8, 6, 4, 2].first { Double($0) * common <= seconds * rate } ?? 2
        // Different notes shouldn't rub against each other for long.
        if alike < 0.1, length > 8 { length = 8 }
        length = min(length, bars.count - 2)
        // An intro that leads up to something is the best place to be gone.
        var arrives = false
        for k in stride(from: 4, through: min(Int(34 * rate / common), bars.count - 2), by: 1) {
            let before = bars[..<k], after = bars[k..<min(k + 2, bars.count)]
            let quiet = before.map(\.level).reduce(0, +) / Float(k), loud = after.map(\.level).reduce(0, +) / Float(after.count)
            let thin = before.map(\.bass).reduce(0, +) / Float(k), full = after.map(\.bass).reduce(0, +) / Float(after.count)
            if loud > 0.65, loud > quiet * 1.5 || (full > thin * 2.2 && loud > quiet * 1.1) {
                if earliest == nil || k <= length + 2 { length = k; arrives = true }
                break
            }
        }
        // The further apart, the earlier the old song starts to move.
        var early = min(max(Int(ceil((abs(apart) / gentle - Double(length) * 2.4) / 4)), abs(apart) > 0.012 ? 2 : 0), earliest == nil ? 10 : 4)

        // The old song leaves at the end of a part, if there's one close to its end.
        let span = Double(length * 4)
        var leave = 0
        if let earliest {
            leave = Int(ceil(beatA.index(of: earliest) / 4)) * 4
            // Someone is waiting: the tempo starts to move at once, the song follows as soon as it fits.
            leave += early * 4
            let room = Double(a.clip.count) - rate * 0.5
            while early > 0, beatA.at(Double(leave) + span) > room { early -= 1; leave -= 4 }
            while length > 2, beatA.at(Double(leave + length * 4)) > room { length -= 2; arrives = false }
            guard beatA.at(Double(leave + length * 4)) <= room else { why = "4"; return nil }
        } else {
            let last = Int(floor((beatA.index(of: Double(body) + bar * 0.3) - span) / 4)) * 4
            var score = -Float.infinity
            for back in 0..<7 {
                let at = last - back * 4, out = beatA.at(Double(at) + span)
                guard beatA.at(Double(at)) > rate else { break }
                guard beatA.at(Double(at) + span + 1.2) < Double(a.clip.count) else { continue }
                let before = a.level(out - bar, out), after = out + bar < Double(a.clip.count) ? a.level(out, out + bar) : 0
                let here = min(abs(before - after), 0.6) - 0.09 * Float(back)
                if here > score { score = here; leave = at }
            }
            guard score > -.infinity else { why = "5"; return nil }
            while early > 0, beatA.at(Double(leave - early * 4)) < rate * 0.5 { early -= 1 }
        }
        let beats = length * 4, lead = early * 4

        // The common beat, in frames from the start of the mix. Beat 0 is where the new song comes in.
        let periodA = (beatA.at(Double(leave + beats)) - beatA.at(Double(leave - lead))) / Double(beats + lead)
        let periodB = (beatB.at(Double(entry) + Double(beats) * factor) - beatB.at(Double(entry))) / Double(beats)
        guard periodA > 0, periodB > 0 else { why = "6"; return nil }
        let off = log(periodB / periodA)
        var at = [0.0]
        for n in 0..<(lead + beats) {
            let x = (Double(n) + 0.5) / Double(lead + beats), s = x * x * (3 - 2 * x)
            at.append(at[n] + periodA * exp(off * s))
        }
        let begin = beatA.at(Double(leave - lead)), from = Int(begin)
        let opening = Int(at[lead]), over = Int(at[lead + beats]), beat = Int(periodB)
        // Then the new song finds its own sound and loudness.
        let ease = Int(min(periodB * 24, rate * 12))
        let coming = min(over - opening + ease, b.clip.count - Int(beatB.at(Double(entry) + Double(beats) * factor)) + over - opening - 9600)
        guard coming > over - opening + beat else { why = "7"; return nil }

        let oldWay = Way(places: (0...(lead + beats)).map { (at[$0], beatA.at(Double(leave - lead + $0)) - (begin - Double(from))) })
        guard let old = warp(a.clip, along: oldWay, from: 0, count: over + beat) else { why = "8"; return nil }
        func play(_ shift: Double) -> Warped? {
            warp(b.clip, along: Way(places: (0...beats).map { (at[lead + $0] - Double(opening), beatB.at(Double(entry) + Double($0) * factor) + shift) }), from: 0, count: coming)
        }
        guard var new = play(0) else { why = "9"; return nil }
        // Laid on top of each other once, and then moved by what's still missing.
        let window = min(over - opening, Int(rate * 16))
        let pulse = Ear(old.audio[opening..<(opening + window)]).pulse(0..<window)
        func missing(_ clip: Clip) -> Int {
            guard pulse.count > 200 else { return 0 }
            let heard = Ear(clip[0..<window]).pulse(0..<window)
            func meet(_ lag: Int) -> Float { (0..<min(pulse.count, heard.count)).reduce(0) { let j = $1 + lag; return j >= 0 && j < heard.count ? $0 + pulse[$1] * heard[j] : $0 } }
            let x = (-8...8).map(meet), k = x.indices.max { x[$0] < x[$1] }!
            guard x[k] > x[8] * 1.02 else { return 0 }
            // Between two steps of 5 ms.
            let bend = k > 0 && k < x.count - 1 ? (x[k - 1] - x[k + 1]) / (2 * (x[k - 1] - 2 * x[k] + x[k + 1]) - 1e-6) : 0
            return Int((Float(k - 8) + min(max(bend, -0.5), 0.5)) * Float(Ear.hop))
        }
        var loose = missing(new.audio)
        if abs(loose) > 72, beatB.at(Double(entry)) + Double(loose) > 0, let better = play(Double(loose)) {
            let rest = missing(better.audio)
            if abs(rest) < abs(loose) { new = better; loose = rest }
        }

        // Where the old song fades out by itself, it's held up against that.
        let lift = held(a, from: from, count: old.audio.count, fading: fading)
        let total = opening + coming
        let A = Bands(old.audio, 0, old.audio.count), B = Bands(new.audio, 0, coming)
        // The new song starts with about the same amount of bass, middle and treble as the old one has, and eases to its own.
        func loudness(_ clip: Clip, _ range: Range<Int>) -> Float {
            guard !range.isEmpty else { return 0 }
            var l: Float = 0, r: Float = 0
            clip.left.withUnsafeBufferPointer { vDSP_measqv($0.baseAddress! + range.lowerBound, 1, &l, vDSP_Length(range.count)) }
            clip.right.withUnsafeBufferPointer { vDSP_measqv($0.baseAddress! + range.lowerBound, 1, &r, vDSP_Length(range.count)) }
            return (l + r).squareRoot()
        }
        let listenA = 0..<min(old.audio.count, max(opening + beat * 8, Int(rate * 8))), full = min(coming, over - opening + beat * 8), listenB = max(0, full - Int(rate * 14))..<full
        let gain = matched(a, b)
        func alikeGain(_ x: Clip, _ y: Clip) -> Float {
            let p = loudness(x, listenA), q = loudness(y, listenB)
            return p > 1e-5 && q > 1e-5 ? min(max(p / q, gain * 0.63, 0.5), gain * 1.6, 1.8) : gain
        }
        let tone = (low: alikeGain(A.low, B.low), mid: alikeGain(A.mid, B.mid), high: alikeGain(A.high, B.high))

        var out = Clip(left: .init(repeating: 0, count: total), right: .init(repeating: 0, count: total))
        let size = Float(over - opening), one = Float(beat), clash = alike < 0.1
        let swap = arrives ? size - one * 2 : Float(at[lead + beats / 2] - at[lead])
        var plain = [Float](repeating: 0, count: total), wanted = plain
        for i in 0..<total {
            var l: Float = 0, r: Float = 0, was: Float = 0, will: Float = 0
            let t = Float(i - opening), x = min(max(t / size, 0), 1)
            if i < old.audio.count {
                let low = fall(t, from: swap - one, over: one * 2), up = lift(i)
                let mid = fall(t, from: size * (clash ? 0.25 : 0.3), over: size * (clash ? 0.5 : 0.65)), high = fall(t, from: size * 0.3, over: size * 0.7)
                l = (A.low.left[i] * low + A.mid.left[i] * mid + A.high.left[i] * high) * up
                r = (A.low.right[i] * low + A.mid.right[i] * mid + A.high.right[i] * high) * up
                was = abs(old.audio.left[i] + old.audio.right[i]) * up
            }
            if i >= opening {
                let j = i - opening, own = smooth(min(max((t - size * 0.45) / (Float(coming) - size * 0.45), 0), 1))
                func g(_ x: Float) -> Float { x + (1 - x) * own }
                let low = rise(t, from: swap - one, over: one * 2) * g(tone.low)
                let mid = rise(t, from: size * (clash ? 0.2 : 0.02), over: size * (clash ? 0.5 : 0.65)) * g(tone.mid), high = rise(t, from: 0, over: size * 0.7) * g(tone.high)
                l += B.low.left[j] * low + B.mid.left[j] * mid + B.high.left[j] * high
                r += B.low.right[j] * low + B.mid.right[j] * mid + B.high.right[j] * high
                will = abs(new.audio.left[j] + new.audio.right[j]) * (gain + (1 - gain) * own)
            }
            out.left[i] = l; out.right[i] = r
            let s = smooth(x)
            plain[i] = (l + r) * (l + r); wanted[i] = was * was * (1 - s) + will * will * s
        }
        even(&out, is: plain, wanted: wanted, from: opening, to: over)

        // Someone who pressed wants to see that it's coming.
        let handover = opening + (earliest != nil ? Int(size * 0.3) : arrives ? Int(size * 0.6) : Int(swap))
        return Mix(audio: out, from: from, handover: handover, clock: clock(new.places.map { ($0.frame + opening, $0.position) }, from: handover, count: total), resume: new.resume,
                   kind: String(format: "blend, %d + %d bars%@, %.1f → %.1f bpm%@, notes %.2f, level %+.1f dB, tone %+.0f %+.0f %+.0f, %.1f ms apart, joins old %@ new %@", early, length, arrives ? " into the first beat" : "", beatA.bpm, beatB.bpm,
                                beatA.steady && beatB.steady ? "" : " (followed)", alike, 20 * log10(gain), 20 * log10(tone.low), 20 * log10(tone.mid), 20 * log10(tone.high), Double(loose) / 48, old.tally, new.tally))
    }

    /// Takes out the dips and bumps that are left when two songs cross: the loudness glides from one to the other.
    static func even(_ out: inout Clip, is plain: [Float], wanted: [Float], from: Int, to: Int) {
        let step = 2400, count = out.count / step
        guard count > 4 else { return }
        func steps(_ x: [Float]) -> [Float] { (0..<count).map { k in x[(k * step)..<((k + 1) * step)].reduce(0, +) / Float(step) } }
        // Over a bit more than a second, so beats stay beats.
        func slow(_ x: [Float]) -> [Float] { x.indices.map { k in let r = max(0, k - 14)...min(x.count - 1, k + 14); return x[r].reduce(0, +) / Float(r.count) } }
        let real = slow(steps(plain)), goal = slow(steps(wanted))
        var gains = (0..<count).map { k -> Float in
            let at = k * step
            guard at > from, at < to, real[k] > 1e-7 else { return 1 }
            let edge = min(Float(at - from), Float(to - at)) / 48000
            return 1 + (min(max((goal[k] / real[k]).squareRoot(), 0.7), 1.4) - 1) * min(edge, 1)
        }
        gains = slow(gains)
        for i in 0..<out.count {
            let x = Float(i) / Float(step) - 0.5, k = min(max(Int(x), 0), count - 2), f = min(max(x - Float(k), 0), 1), g = gains[k] + (gains[k + 1] - gains[k]) * f
            out.left[i] = limit(out.left[i] * g); out.right[i] = limit(out.right[i] * g)
        }
    }

    // MARK: Other speeds

    /// Which moment of a song belongs to which moment of the mix: straight lines between the beats, its own speed outside of them.
    struct Way {
        let places: [(out: Double, song: Double)]
        func at(_ out: Double) -> Double {
            guard let first = places.first, let last = places.last else { return out }
            if out <= first.out { return first.song + out - first.out }
            if out >= last.out { return last.song + out - last.out }
            var low = 0, high = places.count - 1
            while high - low > 1 { let mid = (low + high) / 2; if places[mid].out <= out { low = mid } else { high = mid } }
            let a = places[low], b = places[low + 1]
            return a.song + (out - a.out) / max(b.out - a.out, 1) * (b.song - a.song)
        }
    }

    struct Warped {
        var audio: Clip
        /// Where the song is, every now and then.
        var places: [(frame: Int, position: Double)]
        /// Where it goes on by itself.
        var resume: Int
        var joins: Int, worst: Float, rough: Int, tally: String
    }

    /// A song along another time, at its own pitch. It plays as it is for as long as possible; only when it's a few milliseconds off, a piece is
    /// left out or repeated, at the moment and by the amount where the sound continues as if nothing had happened. Bass and the rest are cut
    /// separately: a bass note takes far longer to repeat itself than a voice, and treble is cut between its hits.
    static func warp(_ clip: Clip, along way: Way, from: Int, count: Int) -> Warped? {
        let top = Int(way.at(Double(count))) + 9600, bottom = max(0, Int(way.at(0)) - 4800)
        guard bottom < clip.count, way.at(0) > -1, top - 9600 < clip.count else { return nil }
        let bands = Bands(clip, bottom, min(top, clip.count) - bottom)
        let start = max(0, Int(way.at(0).rounded()) - bottom)
        func wanted(_ frame: Int) -> Double { way.at(Double(frame)) - Double(bottom) }
        let upper = Cutter(clip: bands.mid, fade: 960, range: 620, loose: 460).run(from: start, count: count, wanted)
        // At the end all have to be at the same place again, so the song can go on from there.
        let last = upper.path.last!, settled = max(last.frame, count - 28800)
        let lower = Cutter(clip: bands.low, fade: 1440, range: 700, loose: 480).run(from: start, count: count, settle: settled, offset: last.place - last.frame, wanted)
        let treble = Cutter(clip: bands.high, fade: 192, range: 200, loose: 240, isTreble: true).run(from: start, count: count, settle: settled, offset: last.place - last.frame, wanted)
        var out = upper.audio
        for part in [lower.audio, treble.audio] {
            out.left = vDSP.add(out.left, part.left); out.right = vDSP.add(out.right, part.right)
        }
        var places = [(frame: Int, position: Double)](), k = 0
        for frame in stride(from: 0, to: count, by: 24000) {
            while k + 1 < upper.path.count, upper.path[k + 1].frame <= frame { k += 1 }
            places.append((frame, Double(upper.path[k].place + frame - upper.path[k].frame + bottom)))
        }
        return Warped(audio: out, places: places, resume: last.place + count - last.frame + bottom, joins: upper.joins, worst: min(upper.worst, 1), rough: upper.rough, tally: [lower, upper, treble].map { "\($0.joins)/\($0.rough)" }.joined(separator: " "))
    }

    private struct Cutter {
        let clip: Clip
        /// How long two pieces overlap, how far around the wanted place to look, and from when on it's worth it.
        let fade: Int, range: Int, loose: Int
        /// Hits and hiss: what counts is that nothing is going on, not that it repeats itself.
        var isTreble = false

        func run(from start: Int, count: Int, settle: Int = .max, offset: Int = 0, _ wanted: (Int) -> Double) -> (audio: Clip, path: [(frame: Int, place: Int)], joins: Int, worst: Float, rough: Int) {
            var out = Clip(left: .init(repeating: 0, count: count), right: .init(repeating: 0, count: count))
            let mono = vDSP.add(clip.left, clip.right), size = clip.count, block = 480
            var written = 0, read = start, path = [(0, start)], joins = 0, worst: Float = 1, rough = 0
            func copy(_ n: Int) {
                let n = min(n, count - written)
                for i in 0..<max(n, 0) where read + i < size && read + i >= 0 { out.left[written + i] = clip.left[read + i]; out.right[written + i] = clip.right[read + i] }
                written += n; read += n
            }
            mono.withUnsafeBufferPointer { m in
                let base = m.baseAddress!
                // How well the song goes on at `b` after having been at `a`.
                func likeness(_ a: Int, _ b: Int, _ step: Int) -> Float {
                    let stride = vDSP_Stride(step)
                    var xy: Float = 0, xx: Float = 0, yy: Float = 0
                    let n = vDSP_Length(fade / step)
                    vDSP_dotpr(base + a, stride, base + b, stride, &xy, n); vDSP_svesq(base + a, stride, &xx, n); vDSP_svesq(base + b, stride, &yy, n)
                    return xy / ((xx * yy).squareRoot() + 1e-5)
                }
                while written < count {
                    let isEnd = written >= settle, ahead = min(written + block, count)
                    let off = isEnd ? Double(offset + written - read) : wanted(ahead) - Double(read + ahead - written)
                    let need = isEnd ? (off == 0 ? 0 : 1) : min(abs(off) / Double(loose), 1.4)
                    guard need > 0.3, read + block + fade + range * 2 + Int(abs(off)) < size, read > range * 2 + Int(abs(off)), written + block + fade < count else { copy(block); continue }
                    var best = (score: -Float.infinity, like: Float(0), at: 0, jump: 0)
                    var usual: Float = 0
                    if isTreble { vDSP_measqv(base + max(0, read - 9600), 1, &usual, vDSP_Length(min(19200, size - max(0, read - 9600)))) }
                    for at in stride(from: 0, to: block, by: 96) {
                        let a = read + at
                        if isTreble {
                            var here: Float = 0, there: Float = 0
                            for jump in isEnd ? [Int(off)] : [Int(off), Int(off) + (off > 0 ? 120 : -120)] where jump != 0 {
                                let from = min(a, a + jump) - 48, n = abs(jump) + fade + 96
                                vDSP_measqv(base + from, 1, &here, vDSP_Length(n)); vDSP_maxmgv(base + from, 1, &there, vDSP_Length(n))
                                let calm = 1 - min((here.squareRoot() + there * 0.25) / (usual.squareRoot() * 2 + 1e-6), 1)
                                if calm > best.score { best = (calm, calm, at, jump) }
                            }
                            continue
                        }
                        // Not in the middle of a drum hit.
                        var first: Float = 0, second: Float = 0
                        vDSP_measqv(base + a - 480, 1, &first, 480); vDSP_measqv(base + a, 1, &second, vDSP_Length(fade))
                        let hit = min(max(log2((second + 1e-7) / (first + 1e-7)) - 1, 0), 3) * 0.06
                        func score(_ jump: Int, _ stride: Int) {
                            let like = likeness(a, a + jump, stride), here = like - hit - 0.05 * Float(abs(Double(jump) - off)) / Float(range)
                            if here > best.score { best = (here, like, at, jump) }
                        }
                        if isEnd { score(Int(off), 1) } else {
                            let low = Int(off) - range, high = Int(off) + range
                            let rough = best
                            best.score = -.infinity
                            for jump in Swift.stride(from: low, through: high, by: 8) where abs(jump) > 24 { score(jump, 4) }
                            let near = best.jump; best.score = -.infinity
                            for jump in (near - 7)...(near + 7) where abs(jump) > 8 { score(jump, 1) }
                            if best.score < rough.score { best = rough }
                        }
                    }
                    // The longer it has waited, the less picky.
                    let enough: Float = isTreble ? (need >= 1.2 || written > count - 7200 ? -1 : 0.75 - 0.35 * Float(max(0, need - 0.3))) : isEnd ? (written > count - 7200 ? -1 : 0.9) : need >= 1 ? -1 : Float(0.995 - 0.25 * max(0, need - 0.3))
                    guard best.like >= enough, best.jump != 0 else { copy(block); continue }
                    copy(best.at)
                    for i in 0..<fade {
                        let x = Float(i) / Float(fade), w = x * x * (3 - 2 * x)
                        out.left[written + i] = clip.left[read + i] * (1 - w) + clip.left[read + best.jump + i] * w
                        out.right[written + i] = clip.right[read + i] * (1 - w) + clip.right[read + best.jump + i] * w
                    }
                    written += fade; read += fade + best.jump
                    path.append((written, read)); joins += 1; worst = min(worst, best.like); if best.like < (isTreble ? 0.3 : 0.7) { rough += 1 }
                }
            }
            return (out, path, joins, worst, rough)
        }
    }
}
