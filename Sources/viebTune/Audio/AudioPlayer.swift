import AVFoundation
import CAudio
import os

/// One thing to play. `others` are other ways to the same file. `fallback` is a server-converted stream, used only if there's no getting or decoding the file itself.
struct AudioItem: Sendable {
    let id: UUID
    var url: URL
    var others: [URL] = []
    let headers: [String: String]
    var fileName: String
    var cacheName: String?
    var fallback: URL?
    /// `url` is a conversion made by the server on the fly.
    var converted = false
    /// A conversion with fewer bytes than this was cut off.
    var least: Int64 = 0
    /// Both channels as one.
    var mono = false
    /// Album and place in it: songs that belong together are never mixed.
    var album: String?
    var place: Int?

    func continues(_ other: AudioItem) -> Bool {
        guard let album, album == other.album, let place, let before = other.place else { return false }
        return place == before + 1
    }
}

struct AudioDetails: Equatable, Sendable {
    var codec = ""
    var sampleRate = 0
    var bits = 0
    var channels = 0
    var converted = false
    /// With its voices taken out.
    var karaoke = false
    var mono = false
}

/// Gapless player: decoder thread → ring buffer → audio unit.
///
/// A song only ends when its audio ends. Network trouble makes it wait, damaged spots are skipped over,
/// and the next song is decoded into the same buffer ahead of time, so there's no gap between them.
final class AudioPlayer: @unchecked Sendable {
    enum Event: Sendable {
        case started(UUID, AudioDetails, duration: Double)
        case ended                       // the last song played to its end
        case stalled(Bool)               // waiting for the network
        case connectionLost(UUID)        // gave up waiting; `resume` tries again from the same spot
        case unplayable(UUID)            // neither the file nor the server's conversion can be decoded
        case refused(UUID)               // the server won't hand out the file
        case silenced                    // the device won't let us play, during a call for example
    }

    /// Called on the main queue.
    var onEvent: ((Event) -> Void)?

    static let rate = 48_000
    private var engine = AVAudioEngine()
    private let ring: OpaquePointer
    private var node: AVAudioSourceNode!
    private let queue = DispatchQueue(label: "audio.decode", qos: .userInitiated)

    /// Where each song starts in the ring's frame count.
    private struct Segment { let id: UUID; let start: Int64; let offset: Double; let details: AudioDetails; let duration: Double }

    private let lock = NSLock()
    private var generation = 0
    private var segments: [Segment] = []
    private var announced: UUID?
    private var announcedDetails: AudioDetails?
    private var next: AudioItem?
    private var sources: [UUID: StreamSource] = [:]
    private var endFrame: Int64?
    private var wantsToPlay = false
    private var pendingPosition: Double = 0
    private var stalled = false
    /// Seconds of music that have to be there before it goes on, once it has run dry. More each time that happens.
    private var reserve = AudioPlayer.firstReserve
    private static let firstReserve = 2.5, mostReserve = 9.0
    /// To start with, a little is enough. It keeps the first note from being torn apart, and nobody hears the difference.
    private static let toStart = 0.3
    private var lost: (item: AudioItem, position: Double)?
    /// The song being decoded (it runs ahead of the one being heard).
    private var decoding: AudioItem?
    /// The mix that's being prepared. Anything else that's started in the meantime makes it pointless.
    private var blending: UUID?
    /// The song being heard.
    private var loaded: AudioItem?
    /// How much louder or quieter the last few songs are played.
    private var factors: [(item: AudioItem, factor: Float)] = []

    private var monitor: DispatchSourceTimer?
    private var idle: DispatchWorkItem?

    init() {
        ring = vo_ring_create(Int32(Self.rate * 12), Int32(Self.rate))
        assemble()
        // The first touch of the output wakes up the Mac's sound system, which takes up to a fifth of a second.
        // Off the main thread, so the window isn't kept waiting; anything that needs the engine waits for this instead.
        wire()
        // Headphones plugged in, output device changed: the engine stops itself, so bring it back.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] note in
            guard let self, note.object as? AVAudioEngine === self.engine else { return }
            self.wired.wait()
            for node in self.nodes { self.engine.disconnectNodeOutput(node) }
            self.connect()
            if self.lock.withLock({ self.wantsToPlay }) { self.startEngine() }
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: 0.1, leeway: .milliseconds(30))
        timer.setEventHandler { [weak self] in self?.tick() }
        monitor = timer
    }

    /// The system threw its sound services away, and everything made with them is of no use any more. What's been decoded still is.
    func rebuild() {
        wired.wait()
        let gains = wantedGains
        gliding?.invalidate(); gliding = nil
        lock.withLock { isWired = false }
        engine = AVAudioEngine()
        #if !os(watchOS)
        equalizer = AVAudioUnitEQ(numberOfBands: 10)
        limiter = Self.makeLimiter()
        #endif
        assemble()
        wire()
        equalize(gains)
    }

    private func wire() {
        wired.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            connect()
            lock.withLock { isWired = true; engine.mainMixerNode.outputVolume = level * level }
            wired.leave()
        }
    }

    private static let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!
    #if os(macOS)
    /// The speaker somebody chose for this app. Nil: the Mac's.
    @MainActor static var device: AudioDeviceID? { get { picked.withLock { $0 } } set { picked.withLock { $0 = newValue } } }
    private static let picked = OSAllocatedUnfairLock<AudioDeviceID?>(initialState: nil)

    /// Goes on out of another speaker. An engine that was sent somewhere once never follows the Mac again, so there's a new one.
    func changeOutput() {
        vo_ring_set_playing(ring, false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [self] in
            wired.wait()
            engine.stop()
            rebuild()
            if lock.withLock({ wantsToPlay }) { startEngine(); vo_ring_set_playing(ring, true) }
        }
    }
    #endif

    private func connect() {
        #if os(macOS)
        // Before anything is connected: the way to the speaker is laid with its sample rate.
        if let device = Self.picked.withLock({ $0 }), engine.outputNode.auAudioUnit.deviceID != device {
            do { try engine.outputNode.auAudioUnit.setDeviceID(device) } catch { NSLog("Speaker: \(error)") }
        }
        #endif
        for (one, after) in zip(nodes, nodes.dropFirst() + [engine.mainMixerNode]) { engine.connect(one, to: after, format: Self.format) }
    }

    private func assemble() {
        let ring = self.ring
        node = AVAudioSourceNode(format: Self.format) { _, _, frames, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            vo_ring_render(ring, buffers[0].mData!.assumingMemoryBound(to: Float.self),
                           buffers[1].mData!.assumingMemoryBound(to: Float.self), Int32(frames))
            return noErr
        }
        engine.attach(node)
        #if !os(watchOS)
        for (band, frequency) in zip(equalizer.bands, Equalizer.frequencies) { band.filterType = .parametric; band.frequency = frequency; band.bandwidth = 1; band.gain = 0; band.bypass = false }
        equalizer.bands.first?.filterType = .lowShelf; equalizer.bands.first?.frequency = 44
        equalizer.bands.last?.filterType = .highShelf; equalizer.bands.last?.frequency = 11_000
        engine.attach(equalizer); engine.attach(limiter)
        #endif
    }

    private var monitoring = false
    private func setMonitoring(_ on: Bool) {
        guard on != monitoring else { return }
        monitoring = on
        if on { monitor?.resume() } else { monitor?.suspend() }
    }

    /// What the sound goes through, one after the other. The watch has no equalizer.
    private var nodes: [AVAudioNode] {
        #if os(watchOS)
        [node]
        #else
        [node, equalizer, limiter]
        #endif
    }

    // MARK: Equalizer

    #if os(watchOS)
    func equalize(_ gains: [Float]) {}
    private var wantedGains: [Float] = [], gliding: Timer?
    #else
    private var equalizer = AVAudioUnitEQ(numberOfBands: 10)
    /// Catches what a boost would push over the top. Leaves everything below that alone.
    private var limiter = makeLimiter()
    private static func makeLimiter() -> AVAudioUnitEffect { AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)) }
    private var wantedGains = [Float](repeating: 0, count: 10)
    private var gliding: Timer?

    /// In small steps, so there's nothing to hear but the change itself.
    func equalize(_ gains: [Float]) {
        wantedGains = gains
        guard gliding == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            var moving = false
            func near(_ now: Float, _ goal: Float) -> Float {
                if abs(goal - now) < 0.02 { return goal }
                moving = true
                return now + min(max((goal - now) * 0.18, -0.6), 0.6)
            }
            for (band, goal) in zip(self.equalizer.bands, self.wantedGains) { let new = near(band.gain, goal); if new != band.gain { band.gain = new } }
            // Half of the highest boost makes room, the limiter does the rest.
            let room = near(self.equalizer.globalGain, -max(0, self.wantedGains.max() ?? 0) / 2)
            if room != self.equalizer.globalGain { self.equalizer.globalGain = room }
            if !moving { timer.invalidate(); self.gliding = nil }
        }
        gliding = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    /// For the development checks: what comes out, before the volume.
    func recordOutput(_ use: @escaping (UnsafePointer<Float>, Int) -> Void) {
        wired.wait()
        limiter.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in if let p = buffer.floatChannelData { use(p[0], Int(buffer.frameLength)) } }
    }

    #endif

    // MARK: Controls (main thread)

    /// Set before the engine is wired, it's applied as soon as it is.
    var volume: Float {
        get { lock.withLock { level } }
        set { lock.withLock { level = newValue; if isWired { engine.mainMixerNode.outputVolume = newValue * newValue } } }
    }
    private var level: Float = 1
    private var isWired = false
    private let wired = DispatchGroup()

    /// Starts `item`. Also used for seeking: what's already downloaded is kept.
    func load(_ item: AudioItem, at position: Double = 0, play: Bool, next upcoming: AudioItem? = nil) {
        wired.wait()
        let (run, old, kept): (Int, [StreamSource], StreamSource?) = lock.withLock {
            generation += 1
            blending = nil
            let keep: Set<UUID> = [item.id, upcoming?.id ?? item.id]
            let old = sources.filter { !keep.contains($0.key) }.map(\.value)
            sources = sources.filter { keep.contains($0.key) }
            segments = []
            reserve = Self.firstReserve
            announced = nil
            next = upcoming
            endFrame = nil
            lost = nil
            pendingPosition = position
            wantsToPlay = play
            decoding = item
            loaded = item
            return (generation, old, sources[item.id])
        }
        // Unblock a decoder that is waiting for data.
        old.forEach { $0.cancel() }
        kept?.interrupt()
        wake.signal()
        vo_ring_set_patience(ring, Int32(Self.toStart * Double(Self.rate)))
        vo_ring_flush(ring)
        if !engine.isRunning { vo_ring_settle(ring) }
        vo_ring_set_playing(ring, play)
        if play { startEngine() }
        setMonitoring(true)
        queue.async { [weak self] in self?.run(item, from: position, generation: run) }
        if let upcoming { prefetch(upcoming) }
    }

    /// Decodes the song being heard again and slips it under the running music without a break.
    /// False if that isn't possible right now, because the next song is already on its way out.
    func swap(_ item: AudioItem) -> Bool {
        let (run, source): (Int, StreamSource?) = lock.withLock {
            guard loaded?.id == item.id, decoding?.id == item.id, lost == nil, currentSegment()?.id == item.id else { return (0, nil) }
            generation += 1
            endFrame = nil
            return (generation, sources[item.id])
        }
        guard run > 0 else { return false }
        source?.interrupt()
        wake.signal()
        queue.async { [weak self] in self?.run(item, from: 0, generation: run, swapping: true) }
        return true
    }

    /// Finds the spot a moment ahead of the playhead and replaces everything after it.
    private func splice(_ item: AudioItem, run: Int) throws -> (Started, Double)? {
        let ahead = Int64(Self.rate) * 35 / 100, safe = Int64(Self.rate) / 10, block = 4096
        let left = UnsafeMutablePointer<Float>.allocate(capacity: block), right = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { left.deallocate(); right.deallocate() }
        func spot(_ ahead: Int64) -> (frame: Int64, position: Double)? {
            lock.withLock {
                guard let segment = currentSegment() else { return nil }
                let frame = min(vo_ring_played(ring) + ahead, vo_ring_written(ring))
                return (frame, segment.offset + Double(max(0, frame - segment.start)) / Double(Self.rate))
            }
        }
        guard let first = spot(ahead) else { return nil }
        let (decoder, details) = try open(item, at: first.position, run: run)
        for attempt in 1...6 {
            guard let (frame, position) = spot(ahead * Int64(attempt)), decoder.seek(position) else { return nil }
            let reader = SongReader(decoder)
            var clip = Clip()
            while clip.count < Self.rate * 3 / 5, case let n = try reader.read(left, right, frames: block), n > 0 { clip.append(left, right, n, voices: decoder.voices) }
            let done: Bool? = lock.withLock {
                guard generation == run else { return nil }
                // Took too long, the music is nearly there already: aim further ahead. With nothing left to play there's nothing to miss.
                guard vo_ring_played(ring) + safe < frame || frame >= vo_ring_written(ring) else { return false }
                func put(_ l: UnsafePointer<Float>?, _ r: UnsafePointer<Float>?) { vo_ring_replace(ring, frame, clip.left, clip.right, l, r, Int32(clip.count), Int32(Self.rate / 5)) }
                if clip.voiceLeft.isEmpty { put(nil, nil) } else { clip.voiceLeft.withUnsafeBufferPointer { l in clip.voiceRight.withUnsafeBufferPointer { r in put(l.baseAddress, r.baseAddress) } } }
                segments.removeAll { $0.start > frame }
                segments.append(Segment(id: item.id, start: frame, offset: position, details: details, duration: decoder.duration))
                return true
            }
            guard let done else { throw Superseded() }
            if done { log?("swapped \(String(format: "%.2f", Double(frame - vo_ring_played(ring)) / Double(Self.rate))) s ahead, attempt \(attempt)"); return (Started(item: item, decoder: decoder, details: details, reader: reader), position) }
        }
        return nil
    }

    /// Goes over into another song right now. The current one plays on until everything's ready for that.
    /// `failed` is called on the main queue if the two can't be mixed.
    func blend(into new: AudioItem, failed: @escaping @MainActor () -> Void) {
        let ticket = UUID()
        let old: AudioItem? = lock.withLock {
            guard let loaded, wantsToPlay, lost == nil else { return nil }
            blending = ticket
            return loaded
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            guard let old, (try? prepare(new, after: old, ticket)) == true else {
                // Something else was chosen: that's no failure.
                let wanted = lock.withLock { () -> Bool in defer { if blending == ticket { blending = nil } }; return old == nil || blending == ticket }
                if wanted { DispatchQueue.main.async { failed() } }
                return
            }
        }
    }

    private func prepare(_ new: AudioItem, after old: AudioItem, _ ticket: UUID) throws -> Bool {
        let rate = Double(Self.rate), block = 4096
        let left = UnsafeMutablePointer<Float>.allocate(capacity: block), right = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { left.deallocate(); right.deallocate() }
        func wanted() -> Bool { lock.withLock { blending == ticket } }
        func run() -> Int { lock.withLock { generation } }
        let begun = Date()
        let (decoder, details) = try open(new, needed: 36, run: run())
        var head = Clip()
        // On a slow connection, less has to do.
        while head.count < Int(34 * rate), !(Date().timeIntervalSince(begun) > 6 && head.count > Int(14 * rate)) {
            guard wanted() else { return false }
            let n = try decoder.decode(left, right, frames: block)
            if n == 0 { break }
            head.append(left, right, n, voices: decoder.voices)
        }
        // The last half minute of the old song tells where its beat is, what comes next is for mixing.
        let (before, _) = try open(old, at: position, run: run())
        let origin = max(0, position - 24)
        guard before.seek(origin) else { return false }
        var past = Clip()
        var lead = 1.2
        for _ in 1...4 {
            let asked = Date(), here = position
            while past.count < Int((here - origin + lead + 34) * rate) {
                guard wanted() else { return false }
                let n = try before.decode(left, right, frames: block)
                if n == 0 { break }
                past.append(left, right, n, voices: before.voices)
            }
            guard let mix = Mixer.now(past, head, earliest: Int((here - origin + lead) * rate), voice: Karaoke.voice) else { return false }
            let begin = Started(item: new, decoder: decoder, details: details, reader: SongReader(decoder, head: head, mix: mix))
            let took = Date().timeIntervalSince(asked)
            let done: (Int, Clip)?? = lock.withLock {
                guard blending == ticket, let segment = currentSegment(), segment.id == old.id, wantsToPlay else { return .some(nil) }
                // Just ahead of what's heard; from there on everything in the buffer is replaced.
                let frame = min(vo_ring_played(ring) + Int64(rate / 4), vo_ring_written(ring))
                let at = Int((segment.offset + Double(max(0, frame - segment.start)) / rate - origin) * rate)
                guard at >= 0, at <= mix.from else { return .none }
                var out = past[at..<mix.from].settled(voice: Karaoke.voice)
                out.append(mix.audio.left, mix.audio.right, mix.audio.count)
                let first = min(Self.rate * 3 / 5, out.count)
                generation += 1
                blending = nil
                endFrame = nil
                next = nil
                decoding = new
                vo_ring_replace(ring, frame, out.left, out.right, nil, nil, Int32(first), Int32(Self.rate / 10))
                segments.removeAll { $0.start > frame }
                for (point, place) in mix.clock { segments.append(Segment(id: new.id, start: frame + Int64(mix.from - at + point), offset: place / rate, details: details, duration: decoder.duration)) }
                for (id, source) in sources where id != new.id { source.interrupt() }
                return (generation, first < out.count ? out[first..<out.count] : Clip())
            }
            guard let outcome = done else { lead = max(lead * 2, took + 1); continue }
            guard let (run, rest) = outcome else { return false }
            log?(String(format: "mix now: %@, begins %.1f s after the press, worked %.2f s", mix.kind, Date().timeIntervalSince(begun) + (Double(mix.from) / rate + origin - position), took))
            queue.async { [weak self] in self?.run(new, from: 0, generation: run, begun: (begin, rest)) }
            return true
        }
        return false
    }

    /// The song to continue with, without a gap. Can change at any time.
    func setNext(_ item: AudioItem?) {
        let redo: (AudioItem, Bool)? = lock.withLock {
            let ahead = decoding?.id != loaded?.id ? decoding?.id : nil
            if let ahead, let loaded {
                // The old next song is already in the buffer: fine if it's still the one, otherwise start over from here.
                return ahead == item?.id ? nil : (loaded, wantsToPlay)
            }
            next = item
            return nil
        }
        if let (current, play) = redo {
            load(current, at: position, play: play, next: item)
        } else if let item {
            wake.signal()
            prefetch(item)
        }
    }

    func resume() {
        let (retry, upcoming) = lock.withLock {
            wantsToPlay = true
            if let lost { sources.removeValue(forKey: lost.item.id)?.cancel() }
            return (lost, next)
        }
        if let retry {
            load(retry.item, at: retry.position, play: true, next: upcoming)
            return
        }
        startEngine()
        wake.signal()
        vo_ring_set_playing(ring, true)
        setMonitoring(true)
    }

    func pause() {
        lock.withLock { wantsToPlay = false }
        vo_ring_set_playing(ring, false)
        release()
    }

    private func release() {
        // Let the fade finish, then release the audio device.
        idle?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.lock.withLock({ self.wantsToPlay }) else { return }
            self.wired.wait()
            self.engine.pause()
            self.setMonitoring(false)
        }
        idle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    func stop() {
        let old = lock.withLock {
            generation += 1
            blending = nil
            defer { sources = [:]; segments = []; announced = nil; next = nil; endFrame = nil; wantsToPlay = false; lost = nil; decoding = nil; loaded = nil; pendingPosition = 0 }
            return Array(sources.values)
        }
        old.forEach { $0.cancel() }
        wake.signal()
        vo_ring_set_playing(ring, false)
        vo_ring_flush(ring)
        release()
    }

    /// Seconds into the current song, as heard.
    var position: Double {
        lock.withLock {
            guard let segment = currentSegment() else { return pendingPosition }
            return segment.offset + Double(max(0, vo_ring_played(ring) - segment.start)) / Double(Self.rate)
        }
    }

    /// How loud six parts of the sound are right now, bass first, 0…1.
    var levels: [Float] {
        var out = [Float](repeating: 0, count: 6)
        vo_ring_levels(ring, &out)
        return out
    }

    /// Nothing that plays now or next still needs the network.
    var downloadsFinished: Bool { lock.withLock { sources.values.allSatisfy(\.isComplete) } }

    private func startEngine() {
        idle?.cancel()
        wired.wait()
        guard !engine.isRunning else { return }
        do {
            #if os(watchOS)
            guard hasOutput else { return findOutput() }
            #elseif os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            #endif
            engine.prepare()
            try engine.start()
        } catch {
            NSLog("Audio engine: \(error)")
            // Not from in here: whoever asked for it is still busy saying that it plays.
            DispatchQueue.main.async { [weak self] in if let self, self.lock.withLock({ self.wantsToPlay }), !self.engine.isRunning { self.onEvent?(.silenced) } }
        }
    }

    #if os(watchOS)
    /// Whether the system has let us play since the last pause. Until then nobody knows where the sound goes.
    private var hasOutput = false
    private var isAsking = false
    /// Out of the headphones that are connected. Without any, the system shows its list of them, and music starts once one is chosen.
    private func findOutput() {
        guard !isAsking else { return }
        isAsking = true
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        session.activate(options: []) { [weak self] worked, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isAsking = false
                guard self.lock.withLock({ self.wantsToPlay }) else { return }
                if worked { self.hasOutput = true; self.startEngine() } else { self.onEvent?(.silenced) }
            }
        }
    }
    /// Headphones went away, or somebody wants others.
    func forgetOutput() { hasOutput = false }
    #endif

    private func currentSegment() -> Segment? {
        let played = vo_ring_played(ring)
        return segments.last { $0.start <= played } ?? segments.first
    }

    // MARK: Watching the playhead (main thread)

    private func tick() {
        var events: [Event] = []
        lock.withLock {
            if let segment = currentSegment(), segment.id != announced || segment.details != announcedDetails {
                announced = segment.id
                announcedDetails = segment.details
                if let decoding, decoding.id == segment.id { loaded = decoding }
                segments.removeAll { $0.start < segment.start }
                events.append(.started(segment.id, segment.details, duration: segment.duration))
            }
            let dry = vo_ring_played(ring) >= vo_ring_written(ring) || vo_ring_holding(ring)
            if let end = endFrame, vo_ring_played(ring) >= end {
                endFrame = nil
                wantsToPlay = false
                events.append(.ended)
            }
            let nowStalled = dry && wantsToPlay && endFrame == nil && lost == nil && events.isEmpty
            if nowStalled != stalled {
                stalled = nowStalled; events.append(.stalled(nowStalled))
                if nowStalled, let segment = currentSegment(), vo_ring_played(ring) - segment.start > Int64(Self.rate) { reserve = min(reserve * 1.6, Self.mostReserve) }
            }
        }
        for event in events { onEvent?(event) }
    }

    private func send(_ event: Event, generation run: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.lock.withLock({ self.generation == run }) else { return }
            self.onEvent?(event)
        }
    }

    // MARK: Decoding (decode queue)

    private func source(for item: AudioItem, url: URL? = nil) -> StreamSource {
        lock.withLock {
            // One that gave up gets another chance when its song's turn comes.
            // But not if it's to be another version of the song now, a smaller one for a slow connection.
            if url == nil, let existing = sources[item.id], existing.isUsable, existing.name == nil || existing.name == item.cacheName { return existing }
            // Already being downloaded ahead of time: carry on with that.
            let early = url == nil ? item.cacheName.flatMap(Preloader.shared.take).flatMap { $0.isUsable ? $0 : nil } : nil
            let source = early ?? StreamSource(url: url ?? item.url, others: url == nil ? item.others : [], headers: item.headers, cacheName: url == nil ? item.cacheName : nil, converted: url != nil || item.converted, least: url == nil ? item.least : 0)
            sources[item.id]?.cancel()
            sources[item.id] = source
            return source
        }
    }

    /// Starts downloading the next song once the current one is fully here.
    private func prefetch(_ item: AudioItem) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            let (wanted, ready) = self.lock.withLock {
                (self.next?.id == item.id && self.sources[item.id] == nil,
                 self.sources.values.allSatisfy(\.isComplete))
            }
            guard wanted else { return }
            if ready { _ = self.source(for: item) } else { self.prefetch(item) }
        }
    }

    /// A rest for the decoder. While the music is paused nothing changes until someone says so.
    private func rest() { _ = wake.wait(timeout: .now() + (lock.withLock { wantsToPlay } ? 0.04 : 2)) }
    private let wake = DispatchSemaphore(value: 0)

    private func current(_ run: Int) -> Bool { lock.withLock { generation == run } }

    private func open(_ item: AudioItem, at position: Double = 0, needed: Double = 0, run: Int) throws -> (any SongDecoder, AudioDetails) {
        var (decoder, details) = try openPlain(item, at: position, needed: needed, run: run)
        if item.mono { decoder = MonoDecoder(decoder); details.mono = true }
        let factor = level(of: item)
        if factor != 1 { decoder = LevelDecoder(decoder, factor: factor) }
        return (decoder, details)
    }

    /// Decided once for each time a song is played: it mustn't change while it's heard.
    private func level(of item: AudioItem) -> Float {
        guard Loudness.isOn else { return 1 }
        if let name = item.cacheName, !Loudness.isKnown(name), lock.withLock({ sources[item.id]?.isComplete }) == true { Loudness.measure(name) }
        let own = Loudness.factor(item.cacheName)
        return lock.withLock {
            if let decided = factors.first(where: { $0.item.id == item.id }) { return decided.factor }
            // Songs that follow each other on an album keep their balance, unless one would stick out.
            let factor = factors.last.flatMap { item.continues($0.item) ? min($0.factor, own * 1.4) : nil } ?? own
            factors = factors.suffix(7) + [(item, factor)]
            return factor
        }
    }
    /// After the setting changed.
    func forgetLevels() { lock.withLock { factors = [] } }

    /// Opens the file itself; if it can't be decoded, the server's converted version.
    private func openPlain(_ item: AudioItem, at position: Double = 0, needed: Double = 0, run: Int) throws -> (any SongDecoder, AudioDetails) {
        if let karaoke = Karaoke.decoder(for: item, at: position, needed: needed, alive: { [weak self] in self?.current(run) ?? false }) { return karaoke }
        func described(_ decoder: AudioDecoder, _ converted: Bool) -> (any SongDecoder, AudioDetails) {
            (decoder, AudioDetails(codec: decoder.codec, sampleRate: decoder.sampleRate, bits: decoder.bits, channels: decoder.channels, converted: converted))
        }
        do {
            return described(try AudioDecoder(source: source(for: item), hint: item.fileName, rate: Self.rate), item.converted)
        } catch let reason as AudioDecoder.Failure where reason != .source {
            guard current(run), let fallback = item.fallback else { throw reason }
            guard let decoder = try? AudioDecoder(source: source(for: item, url: fallback), hint: "stream.mp3", rate: Self.rate) else { throw reason }
            return described(decoder, true)
        }
    }

    private struct Superseded: Error {}

    /// Hands audio to the ring, waiting for room.
    private func emit(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, _ frames: Int, voices: Voices? = nil, run: Int) throws {
        var done = 0
        while done < frames {
            let n = min(frames - done, 4096)
            while vo_ring_space(ring) < n {
                rest()
                guard current(run) else { throw Superseded() }
            }
            // Same lock as `load`, so nothing old slips in behind its flush.
            let kept = lock.withLock {
                guard generation == run else { return false }
                vo_ring_write(ring, left + done, right + done, voices.map { $0.left + done }, voices.map { $0.right + done }, Int32(n))
                return true
            }
            guard kept else { throw Superseded() }
            done += n
        }
    }

    private func emit(_ clip: Clip, run: Int) throws {
        guard !clip.voiceLeft.isEmpty else { return try emit(clip.left, clip.right, clip.count, run: run) }
        try clip.voiceLeft.withUnsafeBufferPointer { l in try clip.voiceRight.withUnsafeBufferPointer { r in
            try emit(clip.left, clip.right, clip.count, voices: Voices(left: l.baseAddress!, right: r.baseAddress!), run: run)
        } }
    }

    /// How much of the singing is heard, where it's known.
    var voice: Float = 1 { didSet { vo_ring_set_voice(ring, voice) } }

    /// Seconds of audio waiting in the ring.
    private var buffered: Double { Double(vo_ring_written(ring) - vo_ring_played(ring)) / Double(Self.rate) }

    private func mark(_ segment: Segment, run: Int) -> Bool {
        lock.withLock {
            guard generation == run else { return false }
            segments.append(segment)
            return true
        }
    }

    private func run(_ first: AudioItem, from position: Double, generation run: Int, swapping: Bool = false, begun: (song: Started, rest: Clip)? = nil) {
        let chunk = 4096
        let left = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        defer { left.deallocate(); right.deallocate() }

        var item = first
        var offset = position
        /// A song that a mix already started, and how it goes on.
        var mixed: Started? = begun?.song
        if let begun { do { try emit(begun.rest, run: run) } catch { return }; trim(keeping: item) }
        if swapping {
            lock.withLock { if generation == run { sources[item.id]?.endInterruption() } }
            do {
                if let (going, at) = try splice(item, run: run) { mixed = going; offset = at }
                else { throw AudioDecoder.Failure.source }
            } catch {
                // Start over from here, with a short fade.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.current(run) else { return }
                    let (play, upcoming) = self.lock.withLock { (self.wantsToPlay, self.next) }
                    self.load(item, at: self.position, play: play, next: upcoming)
                }
                return
            }
        }
        while lock.withLock({
            guard generation == run else { return false }
            sources[item.id]?.endInterruption()
            return true
        }) {
            let decoder: any SongDecoder, about: AudioDetails, reader: SongReader
            if let going = mixed {
                decoder = going.decoder; about = going.details; reader = going.reader
                mixed = nil
            } else {
                do {
                    (decoder, about) = try open(item, at: offset, run: run)
                } catch {
                    guard current(run) else { return }
                    // Let what's already buffered play out before reporting a problem with the next song.
                    waitUntilPlayed(run)
                    report(error, item: item, at: offset, run: run)
                    return
                }
                if offset > 0, !decoder.seek(offset) { offset = 0 }
                reader = SongReader(decoder)
                patient(Self.toStart, run)
                guard mark(Segment(id: item.id, start: vo_ring_written(ring), offset: offset, details: about, duration: decoder.duration), run: run) else { return }
            }

            // The end of the song is kept back for a mix with the next one.
            var tail = Clip()
            let length = decoder.duration
            var given = 0
            do {
                while true {
                    let frames = try reader.read(left, right, frames: chunk)
                    if frames == 0 { break }
                    let reach = min(Transition.current.reach, length / 3)
                    if reach > 3, offset + reader.position / Double(Self.rate) > length - reach {
                        patient(0, run)
                        reader.withVoices { tail.append(left, right, frames, voices: $0) }
                        // Started close to the end: playing comes first.
                        while buffered < 2, tail.count > chunk { try emit(tail[0..<chunk], run: run); tail.removeFirst(chunk) }
                    } else {
                        if tail.count > 0 { try emit(tail, run: run); tail = Clip() }
                        try reader.withVoices { try emit(left, right, frames, voices: $0, run: run) }
                        given += frames
                        if given > Self.rate { patient(nil, run) }
                    }
                }
            } catch is Superseded {
                return
            } catch {
                guard current(run) else { return }
                try? emit(tail, run: run)
                waitUntilPlayed(run)
                let heard = lock.withLock { currentSegment()?.id } == item.id
                report(error, item: item, at: heard ? self.position : 0, run: run)
                return
            }

            do {
                mixed = try mix(tail, of: item, left, right, chunk, run: run)
                if let begun = mixed { item = begun.item; offset = 0; trim(keeping: item); continue }
            } catch { return }

            // Finished decoding. Continue with the next song as soon as one is known.
            patient(0, run)
            lock.withLock { if generation == run { endFrame = vo_ring_written(ring) } }
            while true {
                guard current(run) else { return }
                let (upcoming, ended): (AudioItem?, Bool) = lock.withLock {
                    if let next, endFrame != nil { endFrame = nil; self.next = nil; decoding = next; return (next, false) }
                    return (nil, endFrame == nil)
                }
                if let upcoming { item = upcoming; offset = 0; break }
                if ended { return }
                rest()
            }
            trim(keeping: item)
        }
    }

    /// Sources of songs that are over can go.
    private func trim(keeping item: AudioItem) {
        lock.withLock {
            for id in sources.keys where id != item.id && id != segments.last?.id { sources.removeValue(forKey: id)?.cancel() }
        }
    }

    /// Plays the kept-back end of a song: into the next one if that's ready in time, otherwise plainly.
    private func mix(_ end: Clip, of old: AudioItem, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ chunk: Int, run: Int) throws -> Started? {
        var tail = end
        while tail.count > 0 {
            guard current(run) else { throw Superseded() }
            let kind = Transition.current
            let (upcoming, ready) = lock.withLock { (next, next.flatMap { sources[$0.id]?.isComplete } ?? false) }
            if kind == .off || upcoming.map({ $0.continues(old) || $0.id == old.id }) == true { break }
            if let upcoming, ready, let (decoder, about) = try? open(upcoming, needed: kind.reach + 5, run: run) {
                var head = Clip()
                let wanted = Int(min(kind.reach, decoder.duration / 2) * Double(Self.rate))
                while head.count < wanted, let n = try? decoder.decode(left, right, frames: chunk), n > 0 { head.append(left, right, n, voices: decoder.voices) }
                guard let mix = Mixer.join(tail, head, kind, voice: Karaoke.voice) else { break }
                // The queue may have changed while we were listening.
                let mine = lock.withLock {
                    guard generation == run, next?.id == upcoming.id else { return false }
                    next = nil; decoding = upcoming
                    return true
                }
                guard mine else { continue }
                try emit(tail[0..<mix.from], run: run)
                let start = vo_ring_written(ring)
                for (frame, position) in mix.clock {
                    guard mark(Segment(id: upcoming.id, start: start + Int64(frame), offset: position / Double(Self.rate), details: about, duration: decoder.duration), run: run) else { throw Superseded() }
                }
                try emit(mix.audio, run: run)
                log?("mix: \(mix.kind)")
                return Started(item: upcoming, decoder: decoder, details: about, reader: SongReader(decoder, head: head, mix: mix))
            }
            if buffered < 2 {
                let n = min(chunk, tail.count)
                try emit(tail[0..<n], run: run)
                tail.removeFirst(n)
            } else { rest() }
        }
        try emit(tail, run: run)
        return nil
    }

    /// A song that a mix already began.
    private struct Started { let item: AudioItem; let decoder: any SongDecoder; let details: AudioDetails; let reader: SongReader }

    /// For the development checks.
    var log: ((String) -> Void)?
    /// Everything that goes out, before the volume.
    func record(_ use: @escaping (UnsafePointer<Float>, Int) -> Void) {
        node.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in if let p = buffer.floatChannelData { use(p[0], Int(buffer.frameLength)) } }
    }

    /// What has to be there after running dry. Without a number, what the connection has shown to need.
    private func patient(_ seconds: Double?, _ run: Int) {
        lock.withLock { if generation == run { vo_ring_set_patience(ring, Int32((seconds ?? reserve) * Double(Self.rate))) } }
    }

    private func waitUntilPlayed(_ run: Int) {
        // Nothing more is coming that would be worth waiting for.
        patient(0, run)
        while current(run), vo_ring_played(ring) < vo_ring_written(ring) { rest() }
    }

    private func report(_ error: Error, item: AudioItem, at position: Double, run: Int) {
        guard current(run) else { return }
        switch error as? AudioDecoder.Failure {
        case .format: send(.unplayable(item.id), generation: run)
        case .refused: send(.refused(item.id), generation: run)
        default:
            lock.withLock { lost = (item, position); wantsToPlay = false }
            send(.connectionLost(item.id), generation: run)
        }
    }
}
