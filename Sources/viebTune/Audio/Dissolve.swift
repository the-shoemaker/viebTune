import Accelerate
import Foundation

/// From one song into another that has nothing to do with it: another tempo, another key, no beat at all.
/// The old song's drums melt into a cloud of its own last notes. The cloud has no beat, so none can clash; it drifts into the key of the new song,
/// which swells up out of it and comes in on the one.
extension Mixer {
    private static var rate: Double { Double(AudioPlayer.rate) }

    static func dissolve(_ a: Ear, _ b: Ear, _ beatA: Beats?, _ beatB: Beats?, body: Int, end: Int, start: Int, fading: Int?, earliest: Double? = nil) -> Mix? {
        let solid = beatA.flatMap { $0.isSolid ? $0 : nil }
        let bar = solid.map { $0.period * 4 } ?? rate * 2
        // From here on the old song melts.
        var turn = Double(max(body, Int(rate * 3))) - rate * 2
        if let earliest {
            turn = solid.map { $0.at(ceil($0.index(of: earliest + rate * 2.2) / 4) * 4) } ?? earliest + rate * 2.2
        } else if let solid {
            // At the end of a part, if there's one close to the end of the song.
            let last = floor(solid.index(of: Double(body) + bar * 0.3 - rate * 1.5) / 4) * 4
            var score = -Float.infinity
            for back in 0..<6 {
                let at = solid.at(last - Double(back) * 4)
                guard at > rate * 4 else { break }
                let before = min(a.level(at - bar, at), 1), after = a.level(at, at + bar)
                // Full until the end and calmer after it. Out of a break there'd be nothing to make a cloud of.
                let here = min(max(before - after, 0), 0.5) + before * 1.2 + min(a.level(at - rate, at), 1) * 0.5 - 0.08 * Float(back)
                if here > score { score = here; turn = at }
            }
        }
        turn = min(turn, Double(end) - rate * 0.5)
        guard turn > rate * 2.6, Int(turn) < a.clip.count else { return nil }

        // It leans towards the new tempo on the way there, as far as that goes unnoticed.
        var lean = 0.0, run = 0
        if let solid, let beatB, beatB.isSolid {
            let apart = [1.0, 2, 0.5].map { log(beatB.period * $0 / solid.period) }.min { abs($0) < abs($1) }!
            run = min(earliest == nil ? 32 : 8, Int(solid.index(of: turn) - solid.index(of: earliest ?? rate)))
            run = max(run, 0)
            lean = min(max(apart, -0.0016 * Double(run)), 0.0016 * Double(run)).clamped(0.055)
        }

        // The new song: where it's really there, and its first beat of a bar.
        var arrival = 0.0
        while arrival < rate * 10, b.level(Double(start) + arrival, Double(start) + arrival + rate * 0.4) < 0.6 { arrival += rate * 0.05 }
        let first = beatB.flatMap { $0.isSolid && $0.times[0] - Double(start) < $0.period * 8 ? $0.times[0] : nil } ?? Double(start)
        let quiet = arrival > rate * 1.5
        // A soft beginning lies under the cloud; a loud one waits until the cloud has carried over, for whole bars.
        let pause = quiet ? rate * 1.2 : max(1, (rate * 3.4 / bar).rounded()) * bar * exp(lean)
        let pickup = quiet ? 0 : max(first - Double(start), 0)

        // --- the old song up to the turn and a little on
        let lead = max(rate * 2.2, Double(run) * (solid?.period ?? 0))
        let begin = solid != nil && run > 0 ? solid!.at(solid!.index(of: turn) - Double(run)) : turn - lead
        guard begin > 0 else { return nil }
        let from = Int(begin)
        var way = [(out: 0.0, song: begin)]
        if let solid, run > 0 {
            let k = solid.index(of: turn) - Double(run)
            for n in 0..<(run + 12) {
                let x = min((Double(n) + 0.5) / Double(run), 1), s = x * x * (3 - 2 * x)
                let step = solid.at(k + Double(n + 1)) - solid.at(k + Double(n))
                way.append((way[n].out + step * exp(lean * s), solid.at(k + Double(n + 1))))
            }
        } else { way.append((lead + rate * 8, begin + lead + rate * 8)) }
        let path = Way(places: way)
        let melt = run > 0 ? way[run].out : lead
        let fadeOut = rate * 3.6
        let oldCount = min(Int(melt + fadeOut), Int(melt) + max(a.clip.count - Int(turn) - 12000, 2400))
        guard oldCount > Int(rate * 2) else { return nil }
        var old: Clip
        if run > 0, abs(lean) > 0.0005, let warped = warp(a.clip, along: path, from: 0, count: oldCount) { old = warped.audio } else {
            guard from + oldCount <= a.clip.count else { return nil }
            old = a.clip[from..<(from + oldCount)]
        }

        // --- when the new one comes in
        let one = melt + pause, enter = Int(max(one - pickup, melt * 0.5)), settle = Int(rate * 7)
        let room = b.clip.count - start - 1
        let coming = min(Int(rate * 12), room)
        guard coming > settle else { return nil }
        let total = enter + coming

        // --- the cloud
        let listen = max(0, Int(turn - rate * 2.5))..<min(a.clip.count, Int(turn + rate * 0.8))
        let arrive = Int(min(Double(start) + max(arrival, pickup), Double(b.clip.count) - rate * 4)), ahead = arrive..<(arrive + Int(rate * 3.5))
        let notesA = a.notes(max(0, Int(turn - rate * 6))..<min(a.clip.count, Int(turn + rate))), notesB = b.notes(arrive..<min(b.clip.count, arrive + Int(rate * 8)))
        var shift = 0, fits = -Float.infinity
        for by in -3...3 {
            let here = Notes.likeness((0..<12).map { notesA[(($0 - by) % 12 + 12) % 12] }, notesB) - 0.07 * Float(abs(by))
            if here > fits { fits = here; shift = by }
        }
        let rises = Int(melt - rate * 2.1), leaves = Int(one + (quiet ? max(arrival, rate * 2) : rate * 0.4))
        let cloudA = Cloud.make(a.clip, listen, count: leaves + Int(rate * 4) - rises) { x in
            // In tune with the new song by the time that's heard.
            let at = min(max((Double(x) + Double(rises) - melt) / max(pause * 0.8, 1), 0), 1)
            return pow(2, Double(shift) / 12 * at * at * (3 - 2 * at))
        }
        let swellFrom = Int(melt - rate * 0.4), cloudB = quiet ? nil : Cloud.make(b.clip, ahead, count: Int(one + rate * 2.6) - swellFrom) { _ in 1 }

        let gain = matched(a, b), lift = held(a, from: from, count: oldCount, fading: fading)
        let A = Bands(old, 0, oldCount)
        func size(_ clip: Clip, _ range: Range<Int>) -> Float {
            var x: Float = 0
            let range = max(range.lowerBound, 0)..<min(range.upperBound, clip.count)
            guard !range.isEmpty else { return 0 }
            clip.left.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + range.lowerBound, 1, &x, vDSP_Length(range.count)) }
            return x
        }
        // As loud as the music it's made of, without what the drums add.
        let loudA = max(size(a.clip, listen), size(a.clip, max(0, Int(turn - rate * 14))..<Int(turn)) * 0.8) * 0.8, loudB = size(b.clip, ahead) * gain * 0.8
        let levelA = loudA / max(size(cloudA, 0..<cloudA.count), 1e-5), levelB = cloudB.map { loudB / max(size($0, 0..<$0.count), 1e-5) } ?? 0

        var out = Clip(left: .init(repeating: 0, count: total), right: .init(repeating: 0, count: total))
        var plain = [Float](repeating: 0, count: total), wanted = plain
        let sec = Float(rate), m = Float(melt), o = Float(one), soft = Float(rate * 0.006)
        // It stays until the new song has really begun.
        let parts = quiet ? o + max(Float(arrival) * 0.45, sec) : o - sec * 1.6
        let pa = loudA * loudA * 4, pb = loudB * loudB * 4, outEnd = Float(oldCount)
        for i in 0..<total {
            let t = Float(i)
            var l: Float = 0, r: Float = 0
            if i < oldCount {
                // Drums first, then the rest, and nothing ends at once.
                let up = lift(i), close = min((outEnd - t) / (sec * 0.2), 1)
                let low = fall(t, from: m - sec * 0.2, over: sec * 1.2) * up * close, mid = fall(t, from: m - sec * 1.2, over: sec * 3.6) * up * close, high = fall(t, from: m - sec * 1.6, over: sec * 2.6) * up * close
                l = A.low.left[i] * low + A.mid.left[i] * mid + A.high.left[i] * high
                r = A.low.right[i] * low + A.mid.right[i] * mid + A.high.right[i] * high
            }
            let ca = i - rises
            if ca >= 0, ca < cloudA.count {
                let g = rise(t, from: Float(rises), over: sec * 3) * fall(t, from: parts, over: Float(leaves) + sec * (quiet ? 1.5 : 3.6) - parts) * levelA
                l += cloudA.left[ca] * g; r += cloudA.right[ca] * g
            }
            if let cloudB, case let cb = i - swellFrom, cb >= 0, cb < cloudB.count {
                // Grows ever faster towards the beat and is gone soon after it.
                let x = min(max((t - Float(swellFrom)) / max(o - Float(swellFrom), 1), 0), 1), g = x * x * fall(t, from: o, over: sec * 2.4) * levelB
                l += cloudB.left[cb] * g; r += cloudB.right[cb] * g
            }
            if i >= enter {
                let j = start + i - enter, since = t - Float(enter)
                let own = pow(gain, 1 - smooth(since / Float(coming))) * (quiet ? smooth(min(since / (sec * 2), 1)) : min(since / soft, 1))
                l += b.clip.left[j] * own; r += b.clip.right[j] * own
            }
            out.left[i] = l; out.right[i] = r
            plain[i] = (l + r) * (l + r)
            let s = smooth(min(max((t - m + sec) / ((quiet ? Float(leaves) : o) - m + sec * 2), 0), 1))
            wanted[i] = pa * (1 - s) + pb * s
        }
        // Only where neither song is there by itself.
        even(&out, is: plain, wanted: wanted, from: Int(melt - rate * 0.5), to: quiet ? leaves : Int(one + rate * 0.5))

        let handover = Int(min(one, melt + rate * 2.5))
        let place = Double(start + max(handover - enter, 0))
        var clock = [(frame: handover, position: place)]
        if handover < enter { clock.append((enter, Double(start))) }
        return Mix(audio: out, from: from, handover: handover, clock: clock, resume: start + coming,
                   kind: String(format: "dissolve, %.1f s of cloud, %+d semitones (%.2f), tempo %+.1f%% over %d beats%@, level %+.1f dB", (one - melt) / rate, shift, fits, (exp(-lean) - 1) * 100, run, quiet ? ", under a soft start" : "", 20 * log10(gain)))
    }
}

/// The notes of a short stretch, spread out over as long as you like, without beginnings or ends.
enum Cloud {
    static func make(_ clip: Clip, _ range: Range<Int>, count: Int, pitch: (Int) -> Double) -> Clip {
        let bits = vDSP_Length(15), size = 1 << 15, half = size / 2, hop = size / 4
        var out = Clip(left: .init(repeating: 0, count: max(count, 1)), right: .init(repeating: 0, count: max(count, 1)))
        guard count > 0, range.count > size, let setup = vDSP_create_fftsetup(bits, FFTRadix(kFFTRadix2)) else { return out }
        defer { vDSP_destroy_fftsetup(setup) }
        let window: [Float] = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        var noise = SystemRandomNumberGenerator()
        let width = Double(AudioPlayer.rate) / Double(size)
        // Neither rumble nor hiss.
        let shape = (0..<half).map { k -> Float in
            let f = Double(k) * width
            return Float(f < 90 ? 0 : min((f - 90) / 120, 1) / (1 + pow(f / 3800, 2)))
        }
        func spectrum(_ x: [Float], _ at: Int) -> [Float] {
            var piece = [Float](repeating: 0, count: size)
            for i in 0..<size where at + i < x.count { piece[i] = x[at + i] * window[i] }
            var re = [Float](repeating: 0, count: half), im = re, strength = re
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                piece.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half)) }
                vDSP_fft_zrip(setup, &split, 1, bits, FFTDirection(FFT_FORWARD))
                split.imagp[0] = 0; split.realp[0] = 0
                vDSP_zvabs(&split, 1, &strength, 1, vDSP_Length(half))
            } }
            return strength
        }
        func add(_ strength: [Float], _ ratio: Double, _ phases: [Float], to x: inout [Float], at: Int) {
            var re = [Float](repeating: 0, count: half), im = re
            for k in 1..<half {
                let from = Double(k) / ratio, j = Int(from)
                guard j + 1 < half, shape[k] > 0 else { continue }
                let f = Float(from - Double(j)), m = (strength[j] * (1 - f) + strength[j + 1] * f) * shape[k]
                re[k] = m * cos(phases[k]); im[k] = m * sin(phases[k])
            }
            var piece = [Float](repeating: 0, count: size)
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                vDSP_fft_zrip(setup, &split, 1, bits, FFTDirection(FFT_INVERSE))
                piece.withUnsafeMutableBytes { vDSP_ztoc(&split, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(half)) }
            } }
            let scale = 1 / Float(size)
            for i in 0..<size where at + i >= 0 && at + i < count { x[at + i] += piece[i] * window[i] * scale }
        }
        // It starts in the middle of a piece, so it's all there from the beginning.
        let pieces = count / hop + 5, travel = range.count - size
        for n in 0..<pieces {
            let at = (n - 3) * hop, source = range.lowerBound + Int(Double(travel) * Double(n) / Double(max(pieces - 1, 1)))
            let ratio = pitch(max(0, at + half))
            // Both sides a little different: wide, but still one sound.
            let common = (0..<half).map { _ in Float.random(in: 0..<(2 * .pi), using: &noise) }
            let left = spectrum(clip.left, source), right = spectrum(clip.right, source)
            add(left, ratio, common.map { $0 + Float.random(in: -0.9...0.9, using: &noise) }, to: &out.left, at: at)
            add(right, ratio, common.map { $0 + Float.random(in: -0.9...0.9, using: &noise) }, to: &out.right, at: at)
        }
        return out
    }
}

private extension Double { func clamped(_ most: Double) -> Double { Swift.min(Swift.max(self, -most), most) } }
