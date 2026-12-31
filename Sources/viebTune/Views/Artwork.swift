#if !os(watchOS)
import CoreImage
#endif
import CryptoKit
import ImageIO
import SwiftUI

/// Covers stay here until there are too many, the ones not seen for longest go first. The system's own cache forgets
/// everything whenever the app is in the background, and then every page would fade in anew when you come back.
private final class PictureMemory: @unchecked Sendable {
    private struct Kept { let image: PlatformImage, cost: Int; var seen: Int }
    private let lock = NSLock()
    private var all: [String: Kept] = [:]
    private var total = 0, clock = 0
    #if os(watchOS)
    private static let limit = 24 << 20
    #else
    private static let limit = 200 << 20
    #endif
    private var pressure: DispatchSourceMemoryPressure?

    init() {
        #if os(iOS)
        // Still enough for what's on the screen.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in self?.trim(to: 70 << 20) }
        #endif
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global())
        source.setEventHandler { [weak self, weak source] in self?.trim(to: source?.data.contains(.critical) == true ? 40 << 20 : 90 << 20) }
        source.activate()
        pressure = source
    }

    subscript(_ key: String) -> PlatformImage? {
        lock.withLock { clock += 1; all[key]?.seen = clock; return all[key]?.image }
    }
    func keep(_ image: PlatformImage, _ key: String, cost: Int) {
        let full = lock.withLock {
            clock += 1
            total += cost - (all[key]?.cost ?? 0)
            all[key] = Kept(image: image, cost: cost, seen: clock)
            return total > Self.limit
        }
        if full { trim(to: Self.limit * 4 / 5) }
    }
    func empty() { lock.withLock { all = [:]; total = 0 } }
    private func trim(to size: Int) {
        lock.withLock {
            guard total > size else { return }
            for (key, one) in all.sorted(by: { $0.value.seen < $1.value.seen }) {
                all[key] = nil; total -= one.cost
                if total <= size { break }
            }
        }
    }
}

/// Covers on disk, nothing but the pictures themselves. Up to half a gigabyte, the oldest go first.
enum PictureFiles {
    private static let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(Bundle.main.bundleIdentifier ?? AppInfo.folder)
    private static let folder: URL = {
        let folder = caches.appendingPathComponent("Covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
    private static func file(_ key: String) -> URL { folder.appendingPathComponent(AudioCache.fileName(key)) }
    static func read(_ key: String) -> Data? { try? Data(contentsOf: file(key)) }
    static func write(_ data: Data, _ key: String) { try? data.write(to: file(key), options: .atomic) }
    static func wipe() { try? FileManager.default.removeItem(at: folder); try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    /// Once after starting, in the background.
    static func tidy() {
        // Versions before this one left it to the system's cache, which kept sign-ins beside the pictures.
        for old in ["Artwork", "Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData"] { try? FileManager.default.removeItem(at: caches.appendingPathComponent(old)) }
        #if os(watchOS)
        Storage.prune(folder, limit: 100 << 20)
        #else
        Storage.prune(folder, limit: 500 << 20)
        #endif
    }
}

/// Loads covers through the server's resizer, keeps them in memory and on disk.
actor ImageLoader {
    static let shared = ImageLoader()

    private nonisolated let memory = PictureMemory()
    private var running: [String: Task<PlatformImage?, Never>] = [:]
    private let session: URLSession = {
        // Without the system's cache: it writes down the sign-in that every request carries.
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config, delegate: HTTP.Redirects(), delegateQueue: nil)
    }()

    private static func key(_ path: String, _ size: Int) -> String { "\(size)|\(path)" }

    /// Somebody signed out.
    nonisolated func forget() {
        memory.empty()
        Task { await wipe() }
    }
    private func wipe() {
        PictureFiles.wipe()
        try? FileManager.default.removeItem(at: Self.people)
    }
    private static let people = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("\(Bundle.main.bundleIdentifier ?? AppInfo.folder)/People")

    /// Already loaded: shown immediately, without a fade.
    nonisolated func cached(_ path: String, size: Int) -> PlatformImage? { memory[Self.key(path, size)] }

    /// The cover in any size, to show while the right one is on its way.
    nonisolated func standIn(_ path: String) -> PlatformImage? {
        for size in [1200, 720, 400, 360, 160, 120] { if let hit = cached(path, size: size) { return hit } }
        return nil
    }

    func image(_ path: String, size: Int) async -> PlatformImage? {
        let key = Self.key(path, size)
        if let hit = memory[key] { return hit }
        if let task = running[key] { return await task.value }
        let kept = DownloadFiles.hasCover(path) ? DownloadFiles.cover(path) : nil
        let request = await LibraryStore.shared.client?.imageRequest(path, size: size)
        let task = Task<PlatformImage?, Never> { [session, request] in
            var data = kept.flatMap { try? Data(contentsOf: $0) } ?? PictureFiles.read(key)
            if data == nil, let request, let (loaded, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 { data = loaded; PictureFiles.write(loaded, key) }
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            // Decode here, not on the main thread while scrolling.
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: size,
                           kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { PlatformImage.from($0) }
        }
        running[key] = task
        let image = await task.value
        running[key] = nil
        if let image { memory.keep(image, key, cost: size * size * 4) }
        return image
    }

    // MARK: People

    nonisolated func cachedPicture(_ url: URL) -> PlatformImage? { memory["person|" + url.absoluteString] }

    /// Somebody's picture from the Plex account. Kept as a file of its own: the server asks for them not to be cached, and they'd come anew every time.
    func picture(_ url: URL) async -> PlatformImage? {
        let key = "person|" + url.absoluteString
        if let hit = memory[key] { return hit }
        let folder = Self.people
        let file = folder.appendingPathComponent(SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined())
        let age = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { Date().timeIntervalSince($0) } ?? .infinity
        var data = try? Data(contentsOf: file)
        // Somebody may have chosen a new one: looked up once a day.
        if data == nil || age > 86400, let (new, response) = try? await session.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)), (response as? HTTPURLResponse)?.statusCode == 200 {
            data = new
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? new.write(to: file, options: .atomic)
        }
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 120, kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options).map({ PlatformImage.from($0) }) else { return nil }
        memory.keep(image, key, cost: 120 * 120 * 4)
        return image
    }

    #if !os(watchOS)
    private static let filters = CIContext(options: [.cacheIntermediates: false])

    /// The cover as soft, slightly muted colour.
    func wash(_ path: String) async -> PlatformImage? {
        let key = "wash|" + path
        if let hit = memory[key] { return hit }
        guard let cover = await image(path, size: 120) else { return nil }
        #if os(macOS)
        let pixels = cover.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        let pixels = cover.cgImage
        #endif
        guard let pixels else { return nil }
        let whole = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
        let soft = CIImage(cgImage: pixels).clampedToExtent()
            .applyingGaussianBlur(sigma: Double(pixels.width) / 5)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.85, kCIInputContrastKey: 0.6])
            // The middle only: edges repeat themselves.
            .cropped(to: whole.insetBy(dx: whole.width * 0.1, dy: whole.height * 0.1))
        guard let result = Self.filters.createCGImage(soft, from: soft.extent) else { return nil }
        let image = PlatformImage.from(result)
        memory.keep(image, key, cost: result.width * result.height * 4)
        return image
    }
    #endif
}

struct Artwork: View {
    enum Shape { case rounded(CGFloat), circle }

    let path: String?
    /// Pixels to request.
    var pixels = 360
    var shape = Shape.rounded(8)
    var symbol = "music.note"

    @State private var image: PlatformImage?
    @State private var loadedPath: String?

    private var outline: AnyShape {
        switch shape {
        case .rounded(let r): AnyShape(RoundedRectangle(cornerRadius: r, style: .continuous))
        case .circle: AnyShape(Circle())
        }
    }

    var body: some View {
        let shown = (loadedPath == path ? image : nil) ?? path.flatMap { ImageLoader.shared.cached($0, size: pixels) ?? ImageLoader.shared.standIn($0) }
        Rectangle()
            .fill(.quaternary.opacity(0.6))
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let shown {
                    Image(platform: shown).resizable().interpolation(.high).scaledToFill().transition(.opacity)
                } else {
                    GeometryReader { geo in
                        Image(systemName: symbol)
                            .font(.system(size: geo.size.width * 0.3, weight: .light))
                            .foregroundStyle(.tertiary)
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            }
            .clipShape(outline)
            .overlay { outline.stroke(.white.opacity(0.1), lineWidth: 0.5) }
            .accessibilityHidden(true)
            .task(id: path) {
                guard let path else { image = nil; loadedPath = nil; return }
                if let hit = ImageLoader.shared.cached(path, size: pixels) { image = hit; loadedPath = path; return }
                // Covers that only fly past while scrolling aren't worth a request.
                let asked = ContinuousClock.now
                try? await Task.sleep(for: .milliseconds(40))
                for wait in [1, 2, 4, 8, 15, 30, 60] {
                    guard !Task.isCancelled else { return }
                    let hadOne = ImageLoader.shared.standIn(path) != nil
                    if let new = await ImageLoader.shared.image(path, size: pixels) {
                        guard !Task.isCancelled else { return }
                        // The same picture, only sharper: it just takes the place of the other. Fading would tear it apart while it flies.
                        // From disk it's there in a blink, and a page full of covers fading in is just restless.
                        if hadOne || ContinuousClock.now - asked < .milliseconds(160) { image = new; loadedPath = path } else { withAnimation(.easeOut(duration: 0.2)) { image = new; loadedPath = path } }
                        return
                    }
                    // The connection may come back, or the server turn up elsewhere.
                    try? await Task.sleep(for: .seconds(wait))
                }
            }
    }
}

#if !os(watchOS)
/// A cover blurred beyond recognition. Worked out once as a small picture: blurring live costs the graphics chip dearly in every frame.
struct BlurredCover: View {
    let path: String?
    @State private var image: PlatformImage?
    @State private var shownPath: String?

    var body: some View {
        GeometryReader { geo in
            if let image {
                Image(platform: image).resizable().interpolation(.high).scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height).clipped()
                    .id(shownPath).transition(.opacity)
            }
        }
        .task(id: path) {
            let new = await path.asyncMap { await ImageLoader.shared.wash($0) }
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: image == nil ? 0.4 : 1.2)) { image = new ?? nil; shownPath = path }
        }
    }
}

#endif

/// Behind the player and lyrics: the cover's own colours as soft light, rich but always dark enough for white text.
struct ArtworkBackdrop: View {
    let path: String?
    @State private var tones: [Tone]
    private static let plain = [Tone](repeating: Tone(0.24, 0, 0), count: 9)

    /// In colour from the first moment: the cover was on the screen somewhere already.
    init(path: String?) { self.path = path; _tones = State(initialValue: path.flatMap(Self.kept) ?? Self.plain) }

    @MainActor private static var last: (path: String, tones: [Tone])?
    @MainActor private static func kept(_ path: String) -> [Tone]? {
        if let last, last.path == path { return last.tones }
        guard let new = ImageLoader.shared.tonesAtHand(path) else { return nil }
        last = (path, new)
        return new
    }

    var body: some View {
        MeshGradient(width: 3, height: 3,
                     points: [[0, 0], [0.45, 0], [1, 0], [0, 0.42], [0.58, 0.5], [1, 0.6], [0, 1], [0.6, 1], [1, 1]],
                     colors: tones.map(\.color), smoothsColors: true, colorSpace: .perceptual)
            .overlay { LinearGradient(stops: [.init(color: .black.opacity(0.04), location: 0), .init(color: .black.opacity(0.12), location: 0.5), .init(color: .black.opacity(0.42), location: 1)], startPoint: .top, endPoint: .bottom) }
            .overlay { Grain(strength: 0.045) }
            .task(id: path) {
                let new = await path.asyncMap { await ImageLoader.shared.tones($0) } ?? nil
                guard !Task.isCancelled else { return }
                if let path, let new { Self.last = (path, new) }
                guard tones != new ?? Self.plain else { return }
                withAnimation(.easeInOut(duration: 1.1)) { tones = new ?? Self.plain }
            }
    }
}

extension ImageLoader {
    /// The cover's colours, three by three, as light behind white text.
    func tones(_ path: String) async -> [Tone]? {
        await image(path, size: 160).flatMap(Self.tones(of:))
    }

    /// At once, if the cover has been on the screen in any size.
    nonisolated func tonesAtHand(_ path: String) -> [Tone]? { (cached(path, size: 160) ?? standIn(path)).flatMap(Self.tones(of:)) }

    nonisolated private static func tones(of cover: PlatformImage) -> [Tone]? {
        #if os(macOS)
        guard let pixels = cover.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        #else
        guard let pixels = cover.cgImage else { return nil }
        #endif
        let side = 24
        var data = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &data, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: side, height: side))
        return withExtendedLifetime(context) { (0..<9).map { cell in
            // Colourful spots count more than grey ones, or every mix would end up brown.
            var a = 0.0, b = 0.0, light = 0.0, weight = 0.0, count = 0.0
            for y in 0..<8 { for x in 0..<8 {
                let i = ((cell / 3 * 8 + y) * side + cell % 3 * 8 + x) * 4
                let tone = Tone(red: Double(data[i]) / 255, green: Double(data[i + 1]) / 255, blue: Double(data[i + 2]) / 255), w = tone.chroma + 0.015
                a += tone.chroma * cos(tone.hue * .pi / 180) * w; b += tone.chroma * sin(tone.hue * .pi / 180) * w
                light += tone.light; weight += w; count += 1
            } }
            a /= weight; b /= weight; light /= count
            let chroma = (a * a + b * b).squareRoot()
            return Tone(0.2 + min(light, 0.9) * 0.3, chroma < 0.012 ? chroma : min(chroma * 1.25, 0.14), atan2(b, a) * 180 / .pi)
        } }
    }
}

/// A hint of the cover's colours at the top of a page.
struct CoverWash: View {
    /// One cover, or several side by side whose colours run into each other.
    let paths: [String]
    var strength = 1.0
    init(path: String?, strength: Double = 1) { paths = path.map { [$0] } ?? []; self.strength = strength }
    init(paths: [String], strength: Double = 1) { self.paths = paths; self.strength = strength }
    var body: some View { TopWash(strength: strength) { CoverTones(paths: paths) } }
}

/// The cover's colours without its blacks and whites: a dark edge of a cover used to look like the page fading out.
private struct CoverTones: View {
    let paths: [String]
    @State private var tones: [Tone]?
    @State private var grown: Bool

    /// What was worked out before. A page that opens has its colours from its first moment, instead of starting out black.
    @MainActor private static var known: [[String]: [Tone]] = [:]
    @MainActor private static func ready(_ paths: [String]) -> [Tone]? {
        guard !paths.isEmpty else { return nil }
        if let hit = known[paths] { return hit }
        let found = paths.compactMap { ImageLoader.shared.tonesAtHand($0) }.filter { $0.count == 9 }
        guard found.count == paths.count, let new = mixed(found) else { return nil }
        if known.count > 300 { known = [:] }
        known[paths] = new
        return new
    }
    private static func mixed(_ found: [[Tone]]) -> [Tone]? {
        // Several covers: the most colourful spots of each, taking turns.
        let vivid = found.map { $0.sorted { $0.chroma > $1.chroma } }
        let new: [Tone]? = found.count < 2 ? found.first : (0..<RoundGlows.count).map { vivid[$0 % vivid.count][$0 / vivid.count * 2 % 9] }
        return new.map { all in
            // All about equally light.
            let middle = all.map(\.light).reduce(0, +) / Double(all.count)
            return all.map { Tone(max(0.46, 0.4 + middle * 0.3) + ($0.light - middle) * 0.3, $0.chroma, $0.hue) }
        }
    }

    init(paths: [String]) {
        self.paths = paths
        let tones = Self.ready(paths)
        _tones = State(initialValue: tones); _grown = State(initialValue: tones != nil)
    }

    var body: some View {
        ZStack {
            // Always as big as it gets. Without this, the colours grew out of nothing as a box with edges.
            Color.clear
            if let tones, tones.count != 9 {
                RoundGlows(tones: tones).transition(.opacity)
            } else if let tones {
                MeshGradient(width: 3, height: 3, points: [[0, 0], [0.5, 0], [1, 0], [0, 0.45], [0.55, 0.5], [1, 0.55], [0, 1], [0.5, 1], [1, 1]],
                             colors: tones.map(\.color), smoothsColors: true, colorSpace: .perceptual).transition(.opacity)
            }
        }
        // They spread from the top like light, without an edge.
        .mask {
            GeometryReader { geo in
                let side = hypot(geo.size.width / 2, geo.size.height) * 2
                RadialGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.5), .init(color: .black.opacity(0.5), location: 0.72), .init(color: .clear, location: 1)], center: .center, startRadius: 0, endRadius: side)
                    .frame(width: side * 2, height: side * 2)
                    .scaleEffect(grown ? 1 : 0.18)
                    .position(x: geo.size.width / 2, y: 0)
            }
        }
        .task(id: paths) {
            var new = Self.ready(paths)
            // Known already: they are simply there, like the last time.
            if let new, tones == nil { tones = new; grown = true; return }
            if new == nil {
                var found: [[Tone]] = []
                for path in paths { if let one = await ImageLoader.shared.tones(path), one.count == 9 { found.append(one) } }
                guard !Task.isCancelled else { return }
                new = Self.mixed(found)
                if found.count == paths.count { Self.known[paths] = new }
            }
            if new != nil, !grown { withAnimation(.easeOut(duration: 0.55)) { grown = true } }
            withAnimation(.easeOut(duration: 0.35)) { tones = new }
        }
    }
}

/// Big soft lights of different colours that run into each other, at an angle.
private struct RoundGlows: View {
    let tones: [Tone]
    static let count = 7
    /// Middle (in parts of the width and height), size in parts of the longer side, how flat, and the angle.
    private static let places: [(x: Double, y: Double, size: Double, flat: Double, angle: Double)] = [
        (0.50, 0.75, 1.35, 0.75, -20), (0.04, 0.10, 0.95, 0.80, -32), (0.96, 0.02, 0.90, 0.78, 28), (0.40, -0.12, 0.72, 0.80, -18),
        (0.74, 0.50, 0.70, 0.82, -38), (0.20, 0.62, 0.64, 0.85, 24), (0.60, 0.14, 0.50, 0.90, -30)]
    /// A bell curve: no visible middle and no visible edge.
    private static let bell: [(at: Double, strength: Double)] = (0...16).map { let x = Double($0) / 16; return (x, (exp(-4 * x * x) - exp(-4)) / (1 - exp(-4))) }

    var body: some View {
        GeometryReader { geo in
            let side = max(geo.size.width, geo.size.height)
            ZStack {
                tones[0].color
                ForEach(0..<min(tones.count, Self.count), id: \.self) { i in
                    let place = Self.places[i], color = tones[i].color, size = side * place.size
                    RadialGradient(stops: Self.bell.map { .init(color: color.opacity($0.strength * 0.95), location: $0.at) }, center: .center, startRadius: 0, endRadius: size / 2)
                        .frame(width: size, height: size)
                        .scaleEffect(y: place.flat).rotationEffect(.degrees(place.angle))
                        .position(x: geo.size.width * place.x, y: geo.size.height * place.y)
                }
            }
            .drawingGroup()
        }
        .clipped()
        // Fine grain, or the long soft runs would show steps.
        .overlay { Grain(strength: 0.03) }
    }
}

/// Colours that run out down the page.
struct TopWash<Colors: View>: View {
    var strength = 1.0
    @ViewBuilder let colors: Colors
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        colors
            #if os(macOS)
            .frame(height: 620)
            #endif
            .opacity((scheme == .dark ? 0.42 : 0.3) * strength)
            .mask { // Eased, or the end would show as an edge.
                LinearGradient(stops: (0...12).map { i in
                    let x = Double(i) / 12
                    #if os(macOS)
                    let floor = 0.0
                    #else
                    // The whole screen keeps a little of it: ending in black looked like a mistake.
                    let floor = 0.3
                    #endif
                    return .init(color: .black.opacity(1 - (1 - floor) * x * x * (3 - 2 * x)), location: x)
                }, startPoint: .top, endPoint: .bottom) }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension Optional where Wrapped: Sendable {
    func asyncMap<T>(_ transform: (Wrapped) async throws -> T) async rethrows -> T? {
        if let self { try await transform(self) } else { nil }
    }
}
