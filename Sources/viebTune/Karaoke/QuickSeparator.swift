import Accelerate
import CoreML
import Foundation

/// Takes the voices out of eight seconds of music.
protocol VoiceFinder: Sendable { func vocals(_ left: [Float], _ right: [Float]) async throws -> (left: [Float], right: [Float]) }

/// A much smaller network that runs on the Neural Engine, many times faster than the song plays. It hears about six seconds at a time
/// and works on the spectrum, so that part is done here.
final class QuickSeparator: VoiceFinder, @unchecked Sendable {
    private static let size = 6144, hop = 1024, bins = 3072, frames = 256
    /// What one run covers, in samples.
    private static let span = hop * (frames - 1)
    private static let window: [Float] = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
    private static let overlap: [Float] = {
        var sum = [Float](repeating: 0, count: span + size)
        for k in 0..<frames { for n in 0..<size { sum[k * hop + n] += window[n] * window[n] } }
        return sum.map { max($0, 1e-6) }
    }()
    /// The network answers a little too quietly.
    private static let gain: Float = 1.021

    private let model: MLModel
    private let forward: vDSP_DFT_Setup, inverse: vDSP_DFT_Setup

    init() async throws {
        let config = MLModelConfiguration()
        // Also allowed in the background, unlike the graphics processor.
        config.computeUnits = .cpuAndNeuralEngine
        model = try await MLModel.load(contentsOf: KaraokeModel.quickFile, configuration: config)
        guard let forward = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(Self.size), .FORWARD), let inverse = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(Self.size), .INVERSE) else { throw CocoaError(.featureUnsupported) }
        self.forward = forward; self.inverse = inverse
    }
    deinit { vDSP_DFT_DestroySetup(forward); vDSP_DFT_DestroySetup(inverse) }

    /// Two channels of any length in, the voices in them out.
    func vocals(_ left: [Float], _ right: [Float]) async throws -> (left: [Float], right: [Float]) {
        let count = left.count
        var sum = (left: [Float](repeating: 0, count: count), right: [Float](repeating: 0, count: count)), weight = [Float](repeating: 0, count: count)
        // Runs overlap and fade into each other. Their very ends are the least certain.
        let runs = max(1, Int((Double(count - Self.size) / Double(Self.span - 2 * Self.size)).rounded(.up)))
        for run in 0..<runs {
            let start = runs == 1 ? 0 : (count - Self.span) * run / (runs - 1)
            let part = try await one(left, right, from: start)
            let fade = Self.size
            for i in 0..<Self.span {
                let at = start + i
                guard at >= 0, at < count else { continue }
                let edge = min(i + 1, Self.span - i), w = min(1, Float(edge) / Float(fade))
                sum.left[at] += part.left[i] * w; sum.right[at] += part.right[i] * w; weight[at] += w
            }
        }
        for i in 0..<count { let w = Self.gain / max(weight[i], 1e-6); sum.left[i] *= w; sum.right[i] *= w }
        return sum
    }

    private func one(_ left: [Float], _ right: [Float], from start: Int) async throws -> (left: [Float], right: [Float]) {
        let size = Self.size, hop = Self.hop, bins = Self.bins, frames = Self.frames, span = Self.span, count = left.count
        let input = try MLMultiArray(shape: [1, 4, bins as NSNumber, frames as NSNumber], dataType: .float16)
        let place = input.strides.map(\.intValue)
        input.withUnsafeMutableBytes { raw, _ in
            let p = raw.bindMemory(to: Float16.self).baseAddress!
            var re = [Float](repeating: 0, count: size), im = re, outRe = re, outIm = re
            for k in 0..<frames {
                for n in 0..<size {
                    // Mirrored at the ends.
                    var i = k * hop + n - size / 2
                    if i < 0 { i = -i }
                    if i >= span { i = 2 * span - 2 - i }
                    i += start
                    let inside = i >= 0 && i < count
                    re[n] = inside ? left[i] * Self.window[n] : 0; im[n] = inside ? right[i] * Self.window[n] : 0
                }
                // Both channels in one go, as the two halves of a complex number.
                vDSP_DFT_Execute(forward, re, im, &outRe, &outIm)
                for b in 0..<bins {
                    let m = (size - b) % size, at = b * place[2] + k * place[3]
                    p[at] = Float16((outRe[b] + outRe[m]) / 2); p[place[1] + at] = Float16((outIm[b] - outIm[m]) / 2)
                    p[2 * place[1] + at] = Float16((outIm[b] + outIm[m]) / 2); p[3 * place[1] + at] = Float16((outRe[m] - outRe[b]) / 2)
                }
            }
        }
        let answer = try await model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input": input]))
        guard let output = answer.featureValue(for: "output")?.multiArrayValue, output.dataType == .float16 else { throw CocoaError(.coderInvalidValue) }
        let there = output.strides.map(\.intValue)
        var l = [Float](repeating: 0, count: span + size), r = l
        output.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: Float16.self).baseAddress!
            var re = [Float](repeating: 0, count: size), im = re, outRe = re, outIm = re
            for k in 0..<frames {
                for b in 0..<bins {
                    let at = b * there[2] + k * there[3], lr = Float(p[at]), li = Float(p[there[1] + at]), rr = Float(p[2 * there[1] + at]), ri = Float(p[3 * there[1] + at])
                    re[b] = lr - ri; im[b] = li + rr
                    if b > 0 { re[size - b] = lr + ri; im[size - b] = rr - li }
                }
                re[bins] = 0; im[bins] = 0
                vDSP_DFT_Execute(inverse, re, im, &outRe, &outIm)
                let base = k * hop
                for n in 0..<size { let w = Self.window[n] / Float(size); l[base + n] += outRe[n] * w; r[base + n] += outIm[n] * w }
            }
        }
        let half = size / 2
        return ((0..<span).map { l[$0 + half] / Self.overlap[$0 + half] }, (0..<span).map { r[$0 + half] / Self.overlap[$0 + half] })
    }
}
