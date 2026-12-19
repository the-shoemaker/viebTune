#if canImport(CoreAI)
import CoreAI
import Foundation

/// Runs the big network on eight seconds at a time.
@available(macOS 27, iOS 27, *)
final class Separator: VoiceFinder, @unchecked Sendable {
    /// 44.1 kHz.
    private static let chunk = Stems.chunk
    private static let size = 2048, hop = 441, frames = 801
    private static let window: [Float] = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
    /// Sum of the squared windows over every sample, to undo their overlap.
    private static let overlap: [Float] = {
        var sum = [Float](repeating: 0, count: chunk + size)
        for k in 0..<frames { for n in 0..<size { sum[k * hop + n] += window[n] * window[n] } }
        return sum.map { max($0, 1e-8) }
    }()

    private let function: InferenceFunction

    init(_ unit: ComputeUnitKind = .gpu) async throws {
        let model = try await AIModel(contentsOf: KaraokeModel.file, options: SpecializationOptions(preferredComputeUnitKind: unit))
        guard let function = try model.loadFunction(named: "main") else { throw CocoaError(.featureUnsupported) }
        self.function = function
    }

    /// Two channels of `chunk` samples in, the voices in them out.
    func vocals(_ left: [Float], _ right: [Float]) async throws -> (left: [Float], right: [Float]) {
        let count = Self.chunk, size = Self.size, hop = Self.hop, frames = Self.frames
        let input = [Float16](unsafeUninitializedCapacity: 2 * frames * size) { out, filled in
            for (c, channel) in [left, right].enumerated() {
                channel.withUnsafeBufferPointer { x in
                    for k in 0..<frames {
                        let row = (c * frames + k) * size, start = k * hop - size / 2
                        for n in 0..<size {
                            var i = start + n
                            if i < 0 { i = -i }
                            if i >= count { i = 2 * count - 2 - i }
                            out[row + n] = Float16(x[i])
                        }
                    }
                }
            }
            filled = 2 * frames * size
        }
        var result = try await function.run(inputs: ["frames": NDArray(scalars: input, shape: [1, 2, frames, size])])
        guard let output = result.remove("recon")?.ndArray else { throw CocoaError(.coderInvalidValue) }
        return output.view(as: Float16.self).withUnsafePointer { p, _, _ in
            func channel(_ c: Int) -> [Float] {
                var sum = [Float](repeating: 0, count: count + size)
                sum.withUnsafeMutableBufferPointer { sum in
                    for k in 0..<frames { let row = (c * frames + k) * size, at = k * hop; for n in 0..<size { sum[at + n] += Float(p[row + n]) } }
                }
                return Self.overlap.withUnsafeBufferPointer { w in (0..<count).map { sum[$0 + size / 2] / w[$0 + size / 2] } }
            }
            return (channel(0), channel(1))
        }
    }
}
#endif
