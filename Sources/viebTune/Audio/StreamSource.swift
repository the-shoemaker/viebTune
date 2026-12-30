import CAudio
import CryptoKit
import Foundation

/// A remote audio file you can read like a local one.
///
/// It downloads into a sparse cache file. Reads block until their bytes arrive, jumps start a new range
/// request, and dropped or stalled connections resume where they stopped. The decoder never notices a
/// network hiccup: it just waits. A server that stays unreachable ends in an error, and one that refuses
/// the file is asked for it in another way before that counts as a no.
final class StreamSource: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum State: Equatable {
        case loading, complete
        /// No connection, or it broke for good.
        case failed(String)
        /// The server answered, but won't hand out the file.
        case refused(Int)
    }

    /// How long the server may stay silent before giving up.
    static let patience: TimeInterval = 240

    /// The same file by different routes. Some Plex servers answer 500 for one and deliver the other.
    private var routes: [URL]
    private let headers: [String: String]
    private let partial: URL
    private let final: URL
    private let cond = NSCondition()
    private let file: Int32
    private var ranges: [Range<Int64>] = []
    private var total: Int64 = -1
    private var state = State.loading
    private var cancelled = false
    private var interrupted = false

    /// Made only when the shared one doesn't deliver.
    private var own: URLSession?
    private var task: URLSessionDataTask?
    private var cursor: Int64 = 0
    private var attempts = 0
    private var rejections = 0
    private var busySince: Date?
    private var lastProgress = Date()
    private var supportsRanges = true
    private let converted: Bool
    private let least: Int64
    private var shortages = 0
    let name: String?
    // For measuring the connection.
    private var windowStart = Date(), windowBytes = 0

    /// Everything that's loading right now, for when the network changes.
    private static let live = Live()
    private final class Live: @unchecked Sendable {
        private let lock = NSLock()
        private let table = NSHashTable<StreamSource>.weakObjects()
        func add(_ source: StreamSource) { lock.withLock { table.add(source) } }
        var all: [StreamSource] { lock.withLock { table.allObjects } }
    }

    /// The network is back or a different one: don't sit out timeouts on dead connections.
    static func wakeAll() { for source in live.all { source.wake() } }
    private func wake() {
        cond.withLock {
            guard state == .loading, !cancelled, Date().timeIntervalSince(lastProgress) > (converted ? 10 : 3) else { return }
            attempts = 1
            own?.invalidateAndCancel(); own = nil
            lastProgress = Date()
            start(at: cursor)
        }
    }
    /// The server moved to another address: the same files continue from there.
    static func moveAll(_ addresses: [String: [URL]]) {
        for source in live.all { if let name = source.name, let urls = addresses[name], !urls.isEmpty { source.move(to: urls) } }
    }
    private func move(to urls: [URL]) {
        cond.withLock {
            guard state == .loading, !cancelled, routes.first?.host() != urls[0].host() || routes.first?.port != urls[0].port else { return }
            routes = urls
            attempts = 0; rejections = 0; busySince = nil
            lastProgress = Date()
            start(at: cursor)
        }
    }

    /// `cacheName` identifies the exact file, so a replay needs no network. Nil: don't keep it.
    init(url: URL, others: [URL] = [], headers: [String: String], cacheName: String?, converted: Bool = false, least: Int64 = 0) {
        self.converted = converted; self.least = least
        name = cacheName
        // Conversions are made on the fly and can only be read from the start.
        supportsRanges = !converted
        routes = [url] + others
        self.headers = headers
        let file = cacheName.map(AudioCache.fileName) ?? "stream-\(UUID().uuidString)"
        // Downloaded for good, or from the cache.
        let kept = DownloadFiles.directory.appendingPathComponent(file)
        final = cacheName != nil && FileManager.default.fileExists(atPath: kept.path) ? kept : AudioCache.directory.appendingPathComponent(file)
        partial = AudioCache.directory.appendingPathComponent("\(file).\(UUID().uuidString.prefix(8)).part")
        let finished = cacheName != nil && FileManager.default.fileExists(atPath: final.path)
        self.file = finished ? open(final.path, O_RDONLY) : open(partial.path, O_RDWR | O_CREAT | O_TRUNC, 0o600)
        super.init()
        if finished, self.file >= 0 {
            total = lseek(self.file, 0, SEEK_END)
            ranges = [0..<total]
            state = .complete
            AudioCache.touch(final)
            return
        }
        // The cache holds no personal data worth keeping if the app dies: an unlinked file frees itself.
        if cacheName == nil { unlink(partial.path) }
        keep = cacheName != nil
        cond.withLock { start(at: 0) }
        Self.live.add(self)
    }

    private var keep = false

    /// Connections the library has just used are still open, so a song starts without the back and forth of making a new one.
    /// One of them may have died without a word, though. So if nothing comes, the next try gets a connection of its own.
    private func session(_ patience: inout TimeInterval) -> URLSession {
        // A conversion takes a moment to begin.
        guard attempts > 0 else { patience = converted ? 12 : 4; return HTTP.session }
        patience = converted ? 12 : 8
        if let own { return own }
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 2
        let new = URLSession(configuration: config, delegate: HTTP.Redirects(), delegateQueue: nil)
        own = new
        return new
    }

    deinit {
        own?.invalidateAndCancel()
        if file >= 0 { close(file) }
        if state != .complete { unlink(partial.path) }
    }

    var progress: State { cond.withLock { state } }
    /// Still worth reading from.
    var isUsable: Bool { cond.withLock { !cancelled && (state == .loading || state == .complete) } }
    var isComplete: Bool { cond.withLock { state == .complete } }

    /// Unblocks any waiting read and stops downloading.
    func cancel() {
        cond.withLock {
            cancelled = true
            task?.cancel()
            own?.invalidateAndCancel(); own = nil
            cond.broadcast()
        }
    }

    /// Makes a waiting read return, without losing the download (for seeking inside the same file).
    func interrupt() { cond.withLock { interrupted = true; cond.broadcast() } }
    func endInterruption() { cond.withLock { interrupted = false } }

    // MARK: Reading (decoder threads)

    /// Where one decoder is in the file. Two can read the same one at once, each at its own place.
    ///
    /// The pictures many files begin with are left out: the decoder has no use for them, and on a slow connection the music would only
    /// start once megabytes of cover have come through. The decoder sees a file without them.
    final class Reader {
        let source: StreamSource
        private var position: Int64 = 0
        /// What's left out, by its place in the real file, in order.
        private var gaps: [Range<Int64>]?
        /// Bytes that read differently: a picture's heading says that there's nothing in it.
        private var changed: [Int64: UInt8] = [:]
        /// Smaller ones aren't worth it.
        private static let least: Int64 = 48 * 1024

        init(_ source: StreamSource) { self.source = source }

        func read(into buffer: UnsafeMutablePointer<UInt8>, count: Int) -> Int {
            guard let gaps = gaps ?? look() else { return -1 }
            var place = position, most = Int64(count)
            for gap in gaps {
                if place < gap.lowerBound { most = min(most, gap.lowerBound - place); break }
                place += Int64(gap.count)
            }
            let got = source.read(into: buffer, count: Int(most), at: place)
            guard got > 0 else { return got }
            for (at, byte) in changed where at >= place && at < place + Int64(got) { buffer[Int(at - place)] = byte }
            position += Int64(got)
            return got
        }
        func seek(to offset: Int64) -> Int64 { position = offset; return offset }
        func size() -> Int64 {
            let whole = source.size()
            guard whole > 0, let gaps = gaps ?? look() else { return whole }
            return whole - gaps.reduce(0) { $0 + Int64($1.count) }
        }

        /// Reads the headings at the beginning. Nil if that was interrupted.
        private func look() -> [Range<Int64>]? {
            var found: [Range<Int64>] = [], other: [Int64: UInt8] = [:], at: Int64 = 0, broken = false
            func bytes(_ count: Int) -> [UInt8]? {
                var out = [UInt8](repeating: 0, count: count), have = 0
                while have < count {
                    let got = out.withUnsafeMutableBufferPointer { source.read(into: $0.baseAddress! + have, count: count - have, at: at + Int64(have)) }
                    if got < 0 { broken = true }
                    guard got > 0 else { return nil }
                    have += got
                }
                return out
            }
            guard let head = bytes(10) else { if broken { return nil }; gaps = []; return [] }
            if head.starts(with: Array("ID3".utf8)), head[6...9].allSatisfy({ $0 < 128 }) {
                // Everything the tag says is known from the library.
                let length = head[6...9].reduce(Int64(0)) { $0 << 7 | Int64($1) } + (head[5] & 0x10 != 0 ? 20 : 10)
                if length > Self.least { found.append(0..<length) }
            } else if head.starts(with: Array("fLaC".utf8)) {
                at = 4
                for _ in 0..<64 {
                    guard let block = bytes(4) else { if broken { return nil }; break }
                    let length = block[1...3].reduce(Int64(0)) { $0 << 8 | Int64($1) }
                    // A picture or empty room. It becomes empty room of no length at all.
                    if [1, 6].contains(block[0] & 0x7f), length > Self.least {
                        found.append(at + 4..<at + 4 + length)
                        other[at] = block[0] & 0x80 | 1
                        for i in 1...3 { other[at + Int64(i)] = 0 }
                    }
                    at += 4 + length
                    if block[0] & 0x80 != 0 { break }
                }
            }
            // A heading that promises more than there is: then the file is left as it is.
            let whole = source.size()
            if whole > 0, let last = found.last, last.upperBound >= whole { found = []; other = [:] }
            gaps = found; changed = other
            return found
        }
    }

    private func read(into buffer: UnsafeMutablePointer<UInt8>, count: Int, at readPosition: Int64) -> Int {
        cond.lock()
        defer { cond.unlock() }
        while true {
            if cancelled || interrupted { return -1 }
            if total >= 0, readPosition >= total { return 0 }
            if let range = ranges.first(where: { $0.contains(readPosition) }) {
                let n = min(Int64(count), range.upperBound - readPosition)
                let got = pread(file, buffer, Int(n), off_t(readPosition))
                return got > 0 ? got : -1
            }
            if state != .loading { return -1 }
            // Not there yet. Wait if the download is about to reach it, otherwise fetch it directly.
            let reachable = cursor <= readPosition && readPosition - cursor < 768 * 1024
            if !reachable, supportsRanges { start(at: readPosition) }
            cond.wait(until: Date().addingTimeInterval(1))
        }
    }

    /// Waits for the response headers; -1 when the server doesn't say.
    private func size() -> Int64 {
        cond.lock()
        defer { cond.unlock() }
        while total < 0, !cancelled, !interrupted, state == .loading, ranges.isEmpty { cond.wait(until: Date().addingTimeInterval(1)) }
        return total
    }

    // MARK: Downloading (call with the lock held)

    private func start(at offset: Int64) {
        // A finished session may not be used again.
        guard !cancelled, state == .loading else { return }
        task?.cancel()
        let offset = converted ? 0 : offset
        cursor = offset
        var request = URLRequest(url: routes[0])
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        // Plex turns conversions down for platforms it doesn't know, and it doesn't know "macOS".
        if request.url?.path.contains("/transcode/") == true { request.setValue("iOS", forHTTPHeaderField: "X-Plex-Platform") }
        // Compressed responses would break byte positions.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        var patience = 0.0
        let session = session(&patience)
        request.timeoutInterval = patience // no bytes for this long = stalled, reconnect
        let new = session.dataTask(with: request)
        new.delegate = self
        new.priority = URLSessionTask.highPriority
        task = new
        new.resume()
        windowStart = Date(); windowBytes = 0
    }

    private func firstGap(from offset: Int64) -> Int64? {
        guard total >= 0 else { return nil }
        func gap(after start: Int64) -> Int64? {
            var at = start
            while at < total {
                guard let range = ranges.first(where: { $0.contains(at) }) else { return at }
                at = range.upperBound
            }
            return nil
        }
        return gap(after: offset) ?? gap(after: 0)
    }

    private func add(_ new: Range<Int64>) {
        var merged = new
        ranges.removeAll { range in
            guard range.lowerBound <= merged.upperBound, range.upperBound >= merged.lowerBound else { return false }
            merged = min(range.lowerBound, merged.lowerBound)..<max(range.upperBound, merged.upperBound)
            return true
        }
        ranges.append(merged)
    }

    private func finish() {
        state = .complete
        task = nil
        own?.finishTasksAndInvalidate(); own = nil
        if keep {
            // Another player instance may have finished the same file first; either copy is fine.
            try? FileManager.default.removeItem(at: final)
            try? FileManager.default.moveItem(at: partial, to: final)
            AudioCache.prune()
            if let name { Loudness.measure(name) }
        }
        cond.broadcast()
    }

    private func fail(_ new: State) {
        guard state == .loading else { return }
        state = new
        task = nil
        own?.finishTasksAndInvalidate(); own = nil
        cond.broadcast()
    }

    private func retryLater(_ reason: String) {
        guard !cancelled else { return }
        if Date().timeIntervalSince(lastProgress) > Self.patience { fail(.failed(reason)); return }
        attempts += 1
        let delay = min(0.25 * pow(2, Double(attempts - 1)), 5)
        let waitingTask = task
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.cond.withLock {
                // A jump may have started a newer request meanwhile.
                guard self.task === waitingTask, self.state == .loading else { return }
                if self.attempts > 1 { self.own?.invalidateAndCancel(); self.own = nil }
                self.start(at: self.cursor)
            }
        }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        HTTP.redirected(request, from: response.url ?? task.originalRequest?.url)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        accept(dataTask, response)
    }

    private func accept(_ dataTask: URLSessionDataTask, _ response: URLResponse) -> URLSession.ResponseDisposition {
        cond.lock()
        defer { cond.unlock() }
        guard dataTask === task, let http = response as? HTTPURLResponse else { return .cancel }
        switch http.statusCode {
        case 206:
            if let range = http.value(forHTTPHeaderField: "Content-Range"), let size = range.split(separator: "/").last.flatMap({ Int64($0) }) {
                total = size
            }
        case 200:
            // The whole file, even if we asked for a part.
            if cursor > 0 { supportsRanges = false }
            cursor = 0
            if http.expectedContentLength > 0 { total = http.expectedContentLength }
        case 416 where total < 0 || cursor >= total:
            return .cancel
        default:
            if [408, 429, 502, 503, 504].contains(http.statusCode) {
                // Busy: worth waiting for, but not forever.
                let since = busySince ?? Date()
                busySince = since
                if Date().timeIntervalSince(since) > 20 { fail(.refused(http.statusCode)) }
                return .cancel
            }
            if routes.count > 1 {
                routes.removeFirst()
                let offset = cursor
                start(at: offset)
                return .cancel
            }
            // A server that's starting up can refuse for a moment; real refusals repeat.
            rejections += 1
            if rejections >= 3 { fail(.refused(http.statusCode)) }
            return .cancel
        }
        cond.broadcast()
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        cond.lock()
        defer { cond.unlock() }
        guard dataTask === task, !cancelled else { return }
        var offset = cursor
        for chunk in data.regions {
            let written = chunk.withUnsafeBytes { pwrite(file, $0.baseAddress!, $0.count, off_t(offset)) }
            guard written == chunk.count else { fail(.failed("The disk is full")); dataTask.cancel(); return }
            offset += Int64(written)
        }
        add(cursor..<offset)
        cursor = offset
        attempts = 0
        rejections = 0
        busySince = nil
        lastProgress = Date()
        windowBytes += data.count
        let elapsed = lastProgress.timeIntervalSince(windowStart)
        if elapsed > 1 || (elapsed > 0.2 && total >= 0 && cursor >= total) {
            Bandwidth.measured(Double(windowBytes) * 8 / 1000 / elapsed, converted: converted)
            windowStart = lastProgress; windowBytes = 0
        }
        cond.broadcast()
        // Running into a part we already have: continue at the next hole.
        if supportsRanges, total >= 0, cursor < total, let range = ranges.first(where: { $0.contains(cursor) }), range.upperBound - cursor > 256 * 1024 {
            if let gap = firstGap(from: cursor) { start(at: gap) } else { finish() }
        }
    }

    func urlSession(_ session: URLSession, task finished: URLSessionTask, didCompleteWithError error: Error?) {
        cond.lock()
        defer { cond.unlock() }
        guard finished === task, !cancelled, state == .loading else { return }
        if let error { retryLater(error.localizedDescription); return }
        if let http = finished.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { retryLater("Error \(http.statusCode)"); return }
        // Plex ends a conversion without a word when another one begins.
        if total < 0, cursor < least {
            shortages += 1
            if shortages < 4 { retryLater("The conversion was cut off"); return }
            keep = false
        }
        if total < 0 { total = cursor } // length unknown until now
        if let gap = firstGap(from: cursor) {
            if gap == cursor { retryLater("The connection closed early") } else { start(at: gap) }
        } else {
            finish()
        }
    }
}

/// How fast music arrives, from what was really transferred.
enum Bandwidth {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var value: (kbps: Double, at: Date)?

    /// Nil when nothing was loaded lately.
    static var kbps: Double? { lock.withLock { value.flatMap { Date().timeIntervalSince($0.at) < 900 ? $0.kbps : nil } } }

    static func measured(_ kbps: Double, converted: Bool) {
        lock.withLock {
            guard let old = value else { if !converted || kbps > 600 { value = (kbps, Date()) }; return }
            // A conversion may be held up by the server, so it can only prove that the connection is better than thought.
            if converted, kbps < old.kbps { return }
            // Quick to believe bad news, slower with good ones.
            let weight = kbps < old.kbps ? 0.5 : 0.3
            value = (old.kbps * (1 - weight) + kbps * weight, Date())
        }
    }
    static func forget() { lock.withLock { value = nil } }
}

/// Finished downloads, least recently played files go first when it gets too big.
enum AudioCache {
    static let directory: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(AppInfo.id)/Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Leftovers from a crash.
        for url in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where url.pathExtension == "part" {
            try? FileManager.default.removeItem(at: url)
        }
        return dir
    }()

    /// Gigabytes, set in Settings.
    static var limit: Int64 {
        let gb = UserDefaults.standard.object(forKey: "audioCacheGB") as? Double ?? 4
        return Int64(gb * 1_000_000_000)
    }

    static func fileName(_ key: String) -> String {
        // Asked for every row of a list without a connection, so it has to be quick.
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: SHA256.hash(data: Data(key.utf8)).prefix(16).flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }

    /// Here in full, downloaded or just cached.
    static func has(_ key: String) -> Bool { DownloadFiles.has(key) || FileManager.default.fileExists(atPath: directory.appendingPathComponent(fileName(key)).path) }

    static func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private static func files() -> [(url: URL, size: Int64, date: Date)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        return ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? [])
            .filter { $0.pathExtension != "part" }
            .compactMap { url in
                guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
                return (url, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
            }
    }

    static func size() -> Int64 { files().reduce(0) { $0 + $1.size } }

    static func prune() {
        DispatchQueue.global(qos: .utility).async {
            var entries = files().sorted { $0.date < $1.date }
            var size = entries.reduce(0) { $0 + $1.size }
            while size > limit, entries.count > 1 {
                let oldest = entries.removeFirst()
                try? FileManager.default.removeItem(at: oldest.url)
                size -= oldest.size
            }
        }
    }

    static func clear() {
        for file in files() { try? FileManager.default.removeItem(at: file.url) }
    }
}

/// FFmpeg decoder on top of a `StreamSource`.
final class AudioDecoder {
    enum Failure: Error { case source, refused, format }

    let source: StreamSource
    private let reader: StreamSource.Reader
    private let handle: OpaquePointer

    init(source: StreamSource, hint: String, rate: Int) throws {
        self.source = source
        reader = StreamSource.Reader(source)
        let io = VOSource(
            context: Unmanaged.passUnretained(reader).toOpaque(),
            read: { Int32(Unmanaged<StreamSource.Reader>.fromOpaque($0!).takeUnretainedValue().read(into: $1!, count: Int($2))) },
            seek: { Unmanaged<StreamSource.Reader>.fromOpaque($0!).takeUnretainedValue().seek(to: $1) },
            size: { Unmanaged<StreamSource.Reader>.fromOpaque($0!).takeUnretainedValue().size() })
        var error: Int32 = 0
        guard let handle = vo_open(io, hint, Int32(rate), &error) else {
            throw error == VO_ERROR_SOURCE ? Self.reason(source) : Failure.format
        }
        self.handle = handle
    }

    deinit { vo_close(handle) }

    private static func reason(_ source: StreamSource) -> Failure { if case .refused = source.progress { .refused } else { .source } }

    /// Frames written; 0 at the end.
    func decode(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) throws -> Int {
        let n = vo_decode(handle, left, right, Int32(frames))
        if n < 0 { throw Self.reason(source) }
        return Int(n)
    }

    func seek(_ seconds: Double) -> Bool { vo_seek(handle, seconds) }
    var duration: Double { vo_duration(handle) }
    var codec: String { String(cString: vo_codec(handle)) }
    var sampleRate: Int { Int(vo_source_rate(handle)) }
    var bits: Int { Int(vo_source_bits(handle)) }
    var channels: Int { Int(vo_source_channels(handle)) }
    var damagedPackets: Int { Int(vo_damaged(handle)) }
}
