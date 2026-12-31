import AVFoundation

/// Makes a downloaded song smaller on this device. Servers convert only one song at a time and drop the others,
/// so the original is fetched, which is quick and safe, and the rest happens here.
enum Shrinker {
    enum Failure: Error { case unreadable, incomplete }
    #if os(watchOS)
    /// Nobody looks at the app, it only plays: then the watch stops apps that work hard, so there's a long break after every bit of work.
    nonisolated(unsafe) static var isGentle = false
    #endif

    /// Writes an AAC file and returns its size.
    static func shrink(_ name: String, to new: String, kbps: Int) throws -> Int64 {
        let source = StreamSource(url: DownloadFiles.song(name), headers: [:], cacheName: name)
        let sourceRate = try AudioDecoder(source: source, hint: "track", rate: 48_000).sampleRate
        let rate = sourceRate % 44_100 == 0 ? 44_100 : 48_000
        let decoder = try AudioDecoder(source: source, hint: "track", rate: rate)
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: target) }
        var frames = 0
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: target, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Double(rate), AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: kbps * 1000,
                                                                      AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue], commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192), let data = buffer.floatChannelData else { throw Failure.unreadable }
            while true {
                #if os(watchOS)
                let began = ProcessInfo.processInfo.systemUptime
                defer { if isGentle { Thread.sleep(forTimeInterval: min((ProcessInfo.processInfo.systemUptime - began) * 5, 1)) } }
                #endif
                let n = try decoder.decode(data[0], data[1], frames: 8192)
                guard n > 0 else { break }
                buffer.frameLength = AVAudioFrameCount(n)
                try file.write(from: buffer)
                frames += n
            }
        }
        guard frames > 0, Double(frames) / Double(rate) > decoder.duration * 0.97 else { throw Failure.incomplete }
        let size = Int64((try target.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0)
        guard size > 4096 else { throw Failure.incomplete }
        let place = DownloadFiles.song(new)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.moveItem(at: target, to: place)
        #if !os(macOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: place.path)
        #endif
        return size
    }
}
