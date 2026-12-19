import AVFoundation
import CryptoKit
import Foundation

/// One song, taken apart: the original and its voices side by side in a file, filled piece by piece.
final class Stems: @unchecked Sendable {
    static let rate = 44_100
    /// New audio per step, and how much the network gets to hear around it.
    static let step = 308_700, margin = 22_050, chunk = 352_800
    /// How well a piece has been done: not yet, by the quick network, by the big one.
    enum Level: UInt8, Comparable { case none, quick, fine; static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue } }
    static let directory: URL = {
        let dir = AudioCache.directory.deletingLastPathComponent().appendingPathComponent("Stems", isDirectory: true)
        // Only worth keeping while the app runs: 80 MB per song.
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    let item: AudioItem
    private let cond = NSCondition()
    private let file: Int32
    private(set) var frames = 0
    private var done: [Level] = []
    private(set) var details = AudioDetails()
    private var broken = false

    init(_ item: AudioItem) {
        self.item = item
        let path = Self.directory.appendingPathComponent(UUID().uuidString).path
        file = open(path, O_RDWR | O_CREAT | O_TRUNC, 0o600)
        unlink(path) // goes away with the last reader
    }
    deinit { close(file) }

    var isOpen: Bool { cond.withLock { frames > 0 } }
    var isBroken: Bool { cond.withLock { broken } }
    var isFinished: Bool { cond.withLock { frames > 0 && done.allSatisfy { $0 > .none } } }
    var isFine: Bool { cond.withLock { frames > 0 && done.allSatisfy { $0 == .fine } } }
    var duration: Double { Double(cond.withLock { frames }) / Double(Self.rate) }
    var share: Double { cond.withLock { done.isEmpty ? 0 : Double(done.filter { $0 > .none }.count) / Double(done.count) } }
    func fail() { cond.withLock { broken = true; cond.broadcast() } }

    /// Writes the whole song into the file, so far without its voices taken out. Needs the finished download.
    func fill() throws {
        guard let name = item.cacheName, AudioCache.has(name) else { throw AudioDecoder.Failure.source }
        let source = StreamSource(url: item.url, headers: item.headers, cacheName: name)
        let decoder = try AudioDecoder(source: source, hint: item.fileName, rate: Self.rate)
        var left = [Float](repeating: 0, count: 8192), right = left, total = 0
        var row = [Int16](repeating: 0, count: 8192 * 4)
        while case let n = try decoder.decode(&left, &right, frames: 8192), n > 0 {
            for i in 0..<n { row[i * 4] = Self.short(left[i]); row[i * 4 + 1] = Self.short(right[i]) }
            guard pwrite(file, row, n * 8, off_t(total * 8)) == n * 8 else { throw CocoaError(.fileWriteOutOfSpace) }
            total += n
        }
        guard total > Self.rate else { throw AudioDecoder.Failure.format }
        // Taken apart before: the voices only have to be read.
        let known = SavedVoices.read(name, frames: total, into: file)
        cond.withLock {
            frames = total
            done = .init(repeating: known, count: (total + Self.step - 1) / Self.step)
            details = AudioDetails(codec: decoder.codec, sampleRate: decoder.sampleRate, bits: decoder.bits, channels: decoder.channels, karaoke: true)
            cond.broadcast()
        }
    }

    /// Only the voices, one block after the other.
    func voices(_ each: (UnsafePointer<Int16>, Int) throws -> Void) throws {
        let total = cond.withLock { frames }
        var row = [Int16](repeating: 0, count: 8192 * 4), out = [Int16](repeating: 0, count: 8192 * 2), at = 0
        while at < total {
            let n = min(8192, total - at)
            guard pread(file, &row, n * 8, off_t(at * 8)) == n * 8 else { throw CocoaError(.fileReadUnknown) }
            for i in 0..<n { out[i * 2] = row[i * 4 + 2]; out[i * 2 + 1] = row[i * 4 + 3] }
            try each(out, n)
            at += n
        }
    }

    private static func short(_ x: Float) -> Int16 { Int16(max(-1, min(1, x)) * 32767) }

    /// The first piece that's missing from a position on; nil when everything after it is there.
    func missing(from seconds: Double, _ level: Level = .quick) -> Int? {
        cond.withLock { let first = min(max(0, Int(seconds * Double(Self.rate)) / Self.step), max(0, done.count - 1)); return done.indices.dropFirst(first).first { done[$0] < level } }
    }

    /// Seconds that can be played from a position on.
    func ready(from seconds: Double) -> Double {
        guard isOpen else { return 0 }
        guard let gap = missing(from: seconds) else { return .infinity }
        return max(0, Double(gap * Self.step) / Double(Self.rate) - seconds)
    }

    func separate(_ piece: Int, with finder: any VoiceFinder, _ level: Level) async throws {
        let start = piece * Self.step - Self.margin
        var left = [Float](repeating: 0, count: Self.chunk), right = left
        var row = [Int16](repeating: 0, count: Self.chunk * 4)
        let first = max(0, start)
        let want = min(frames - first, Self.chunk - (first - start))
        guard want > 0, pread(file, &row, want * 8, off_t(first * 8)) == want * 8 else { throw CocoaError(.fileReadUnknown) }
        for i in 0..<want { left[first - start + i] = Float(row[i * 4]) / 32767; right[first - start + i] = Float(row[i * 4 + 1]) / 32767 }
        let voice = try await finder.vocals(left, right)
        let count = min(Self.step, frames - piece * Self.step), at = off_t(piece * Self.step * 8)
        let before = cond.withLock { done[piece] }
        // The quick network was slower than the big one: nothing to add.
        guard before < level else { return }
        if before > .none { guard pread(file, &row, count * 8, at) == count * 8 else { throw CocoaError(.fileReadUnknown) } }
        // Keep the original next to it, so reading one piece takes one read.
        for i in 0..<count {
            let from = Self.margin + i
            var l = voice.left[from], r = voice.right[from]
            // Better voices fade in and out at the ends, or every change from one network to the other would click.
            if before > .none {
                let w = min(1, Float(min(i, count - 1 - i)) / 4096)
                if w < 1 { l = l * w + Float(row[i * 4 + 2]) / 32767 * (1 - w); r = r * w + Float(row[i * 4 + 3]) / 32767 * (1 - w) }
            }
            row[i * 4] = Self.short(left[from]); row[i * 4 + 1] = Self.short(right[from])
            row[i * 4 + 2] = Self.short(l); row[i * 4 + 3] = Self.short(r)
        }
        guard pwrite(file, row, count * 8, at) == count * 8 else { throw CocoaError(.fileWriteOutOfSpace) }
        cond.withLock { done[piece] = level; cond.broadcast() }
    }

    /// Original and voices, interleaved. Waits for pieces still being worked on; nil once `alive` says stop.
    func read(_ at: Int, _ count: Int, into row: inout [Int16], alive: () -> Bool) -> Int? {
        cond.lock()
        guard at < frames else { cond.unlock(); return 0 }
        let n = min(count, frames - at, Self.step - at % Self.step)
        while done[at / Self.step] == .none {
            if broken || !alive() { cond.unlock(); return nil }
            cond.wait(until: Date().addingTimeInterval(0.1))
        }
        cond.unlock()
        return pread(file, &row, n * 8, off_t(at * 8)) == n * 8 ? n : nil
    }
}

/// Voices of songs that were taken apart completely, kept without loss so a song never has to be done twice. The least recently sung go first.
enum SavedVoices {
    #if os(macOS)
    static let limit: Int64 = 3_000_000_000
    #else
    static let limit: Int64 = 1_000_000_000
    #endif
    private static let directory: URL = {
        let dir = AudioCache.directory.deletingLastPathComponent().appendingPathComponent("Voices", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private static func file(_ name: String, _ level: Stems.Level) -> URL {
        directory.appendingPathComponent(SHA256.hash(data: Data(name.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + (level == .fine ? ".caf" : "-quick.caf"))
    }
    /// The best that's there.
    private static func level(_ name: String) -> Stems.Level { [.fine, .quick].first { FileManager.default.fileExists(atPath: file(name, $0).path) } ?? .none }
    static func has(_ name: String) -> Bool { level(name) > .none }
    static func size(_ name: String) -> Int64 { Int64((try? file(name, level(name)).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }

    static func save(_ stems: Stems) throws {
        let level: Stems.Level = stems.isFine ? .fine : .quick
        guard let name = stems.item.cacheName, stems.isFinished, self.level(name) < level else { return }
        let part = directory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: part) }
        do {
            let out = try AVAudioFile(forWriting: part, settings: [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: Stems.rate, AVNumberOfChannelsKey: 2, AVEncoderBitDepthHintKey: 16], commonFormat: .pcmFormatInt16, interleaved: true)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: 8192) else { throw CocoaError(.featureUnsupported) }
            try stems.voices { p, n in
                buffer.int16ChannelData![0].update(from: p, count: n * 2)
                buffer.frameLength = AVAudioFrameCount(n)
                try out.write(from: buffer)
            }
        }
        try FileManager.default.moveItem(at: part, to: file(name, level))
        if level == .fine { try? FileManager.default.removeItem(at: file(name, .quick)) }
        prune()
    }

    /// Tells how good they are. None if there's nothing (or not exactly this song) to read.
    static func read(_ name: String, frames: Int, into descriptor: Int32) -> Stems.Level {
        let level = level(name), url = file(name, level)
        guard level > .none, let saved = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true), saved.length == frames,
              let buffer = AVAudioPCMBuffer(pcmFormat: saved.processingFormat, frameCapacity: 8192) else { return .none }
        var row = [Int16](repeating: 0, count: 8192 * 4), at = 0
        while at < frames {
            guard (try? saved.read(into: buffer, frameCount: AVAudioFrameCount(min(8192, frames - at)))) != nil, buffer.frameLength > 0 else { return .none }
            let n = Int(buffer.frameLength), voices = buffer.int16ChannelData![0]
            guard pread(descriptor, &row, n * 8, off_t(at * 8)) == n * 8 else { return .none }
            for i in 0..<n { row[i * 4 + 2] = voices[i * 2]; row[i * 4 + 3] = voices[i * 2 + 1] }
            guard pwrite(descriptor, row, n * 8, off_t(at * 8)) == n * 8 else { return .none }
            at += n
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return level
    }

    private static func all() -> [(url: URL, size: Int64, date: Date)] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []).map {
            let v = try? $0.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return ($0, Int64(v?.fileSize ?? 0), v?.contentModificationDate ?? .distantPast)
        }
    }
    static func total() -> Int64 { all().reduce(0) { $0 + $1.size } }
    static func clear() { for file in all() { try? FileManager.default.removeItem(at: file.url) } }
    private static func prune() {
        var files = all().sorted { $0.date < $1.date }, sum = files.reduce(0) { $0 + $1.size }
        while sum > limit, files.count > 1 { let old = files.removeFirst(); sum -= old.size; try? FileManager.default.removeItem(at: old.url) }
    }
}

/// Plays a taken-apart song: the original, with its voices alongside.
final class StemDecoder: SongDecoder {
    private let stems: Stems
    private let alive: () -> Bool
    private let converter: AVAudioConverter
    private let input: AVAudioPCMBuffer
    private var output: AVAudioPCMBuffer
    private var at = 0
    private var row = [Int16](repeating: 0, count: 4096 * 4)
    private var ended = false

    init?(_ stems: Stems, alive: @escaping () -> Bool) {
        guard let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 4) else { return nil }
        let from = AVAudioFormat(standardFormatWithSampleRate: Double(Stems.rate), channelLayout: layout)
        let to = AVAudioFormat(standardFormatWithSampleRate: Double(AudioPlayer.rate), channelLayout: layout)
        guard let converter = AVAudioConverter(from: from, to: to),
              let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: 4096), let output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: 4096) else { return nil }
        self.stems = stems; self.alive = alive; self.converter = converter; self.input = input; self.output = output
    }

    var voices: Voices? { output.floatChannelData.map { Voices(left: $0[2], right: $0[3]) } }

    func decode(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) throws -> Int {
        guard !ended else { return 0 }
        // The converter fills whatever fits.
        if Int(output.frameCapacity) != frames, let fitting = AVAudioPCMBuffer(pcmFormat: output.format, frameCapacity: AVAudioFrameCount(frames)) { output = fitting }
        var stopped = false, error: NSError?
        let status = converter.convert(to: output, error: &error) { [self] _, state in
            guard !stopped, let n = stems.read(at, 4096, into: &row, alive: alive) else { stopped = true; state.pointee = .noDataNow; return nil }
            guard n > 0, let out = input.floatChannelData else { state.pointee = .endOfStream; return nil }
            for c in 0..<4 { let channel = out[c]; for i in 0..<n { channel[i] = Float(row[i * 4 + c]) / 32767 } }
            input.frameLength = AVAudioFrameCount(n)
            at += n
            state.pointee = .haveData
            return input
        }
        if stopped { throw AudioDecoder.Failure.source }
        if status == .error { throw AudioDecoder.Failure.format }
        let n = min(Int(output.frameLength), frames)
        left.update(from: output.floatChannelData![0], count: n)
        right.update(from: output.floatChannelData![1], count: n)
        if status == .endOfStream || n == 0 { ended = true }
        return n
    }

    func seek(_ seconds: Double) -> Bool {
        at = min(max(0, Int((seconds * Double(Stems.rate)).rounded())), stems.frames)
        converter.reset()
        ended = false
        return true
    }

    var duration: Double { stems.duration }
    var codec: String { stems.details.codec }
    var sampleRate: Int { stems.details.sampleRate }
    var bits: Int { stems.details.bits }
    var channels: Int { stems.details.channels }
}
