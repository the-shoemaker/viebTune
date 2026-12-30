import SwiftUI

/// Everything there is to know about one song: how it reaches your ears, its file, what it belongs to and what you've done with it.
/// iPhone: a sheet to pull down. Mac: a card over the window that a click beside it or Escape closes.
struct SongInfoSheet: ViewModifier {
    var active = true
    private var nav: Navigator { .shared }

    func body(content: Content) -> some View {
        #if os(iOS)
        content.sheet(item: Binding(get: { active ? nav.info : nil }, set: { if active { nav.info = $0 } })) { track in
            SongInfo(track: track)
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationContentInteraction(.scrolls)
                .presentationBackground { ArtworkBackdrop(path: track.thumb).overlay(.black.opacity(0.12)) }
        }
        #else
        content.overlay {
            ZStack {
                if active, let track = nav.info {
                    Color.black.opacity(0.32).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { nav.hideInfo() }.transition(.opacity)
                        .accessibilityHidden(true)
                    SongInfo(track: track)
                        .frame(maxWidth: 700, maxHeight: 700).fixedSize(horizontal: false, vertical: true)
                        .background { ArtworkBackdrop(path: track.thumb) }
                        .clipShape(.rect(cornerRadius: 24, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
                        .shadow(color: .black.opacity(0.4), radius: 34, y: 14)
                        .padding(24)
                        .background { Button("Close") { nav.hideInfo() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
                        .transition(Platform.reduceMotion ? .opacity : .scale(scale: 0.95).combined(with: .opacity))
                        .id(track.id)
                }
            }
        }
        #endif
    }
}

struct SongInfo: View {
    let track: Item
    @State private var facts: SongFacts?
    @State private var output = Output.now.map { Device(name: $0.name, rate: $0.rate) }
    @State private var tall: CGFloat = 0
    private struct Device: Equatable { let name: String, rate: Double }

    private var player: Player { .shared }
    private var nav: Navigator { .shared }
    private var song: Item { facts?.song ?? track }
    private var isPlaying: Bool { player.track?.ratingKey == track.ratingKey }

    /// The file this app plays. Until the server has told more, what's in the lists.
    private var file: SongFacts.File? {
        guard var file = facts.flatMap({ facts in facts.files.first(where: \.isPlayed) ?? facts.files.first }) ?? track.part.map({ .init(id: $0.key, container: $0.container, codec: $0.codec, bitrate: $0.bitrate, size: $0.size, isPlayed: true) }) else { return nil }
        // What the decoder found counts, if it had the original.
        if isPlaying, !player.details.converted, player.origin?.kbps == nil {
            let found = player.details
            if file.sampleRate == nil, found.sampleRate > 0 { file.sampleRate = found.sampleRate }
            if file.bits == nil, found.bits > 0, SongFacts.File.isLossless(file.codec ?? "") { file.bits = found.bits }
            if file.channels == nil, found.channels > 0, !found.mono { file.channels = found.channels }
        }
        return file
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header.padding(.bottom, 4)
                #if os(macOS)
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) { if isPlaying { hearing }; about(file) }
                    VStack(spacing: 14) { belongs; you; versions }
                }
                #else
                if isPlaying { hearing }
                about(file); versions; belongs; you
                #endif
            }
            .padding(Self.edge)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
        }
        .scrollIndicators(.never)
        #if os(macOS)
        // As high as what's in it, up to what the window has room for.
        .frame(idealHeight: tall > 0 ? tall : 480, maxHeight: tall > 0 ? tall : 480)
        .overlay(alignment: .topTrailing) {
            Button { nav.hideInfo() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 28, height: 28).background(.white.opacity(0.14), in: .circle).contentShape(.circle) }
                .buttonStyle(.plain).padding(14).help("Close").accessibilityLabel("Close")
        }
        #endif
        .foregroundStyle(.white).tint(.white).environment(\.colorScheme, .dark)
        .task(id: track.ratingKey) {
            guard let found = try? await LibraryStore.shared.client?.facts(track), !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.35)) { facts = found }
        }
        .task {
            // Headphones come and go while it's open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                let now = Output.now.map { Device(name: $0.name, rate: $0.rate) }
                if now != output { withAnimation(.smooth(duration: 0.3)) { output = now } }
            }
        }
    }
    private static let edge: CGFloat = Platform.isTouch ? 18 : 20

    // MARK: On top

    private var header: some View {
        HStack(spacing: 16) {
            Artwork(path: track.thumb, pixels: 300, shape: .rounded(11)).frame(width: 84, height: 84).shadow(color: .black.opacity(0.3), radius: 10, y: 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.scaled(size: 19, weight: .bold)).lineLimit(2)
                Text(track.artistName).font(.scaled(size: 14)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                if let file { FlowingMarks(marks: marks(file)).padding(.top, 6) }
            }
            Spacer(minLength: Platform.isTouch ? 0 : 30)
        }
        .padding(.top, Platform.isTouch ? 10 : 0)
        .accessibilityElement(children: .combine)
    }

    /// What people look for first: how good is it?
    private func marks(_ file: SongFacts.File) -> [String] {
        [Self.verdict(file), file.codec.map(Self.name), Self.depth(file), file.sampleRate.map(Self.hertz), file.sampleRate == nil ? file.bitrate.map(Self.speed) : nil].compactMap { $0 }
    }

    // MARK: How it gets to your ears

    private struct Step: Identifiable { let symbol: String, title: String, detail: String; var id: String { symbol } }
    private var steps: [Step] {
        var all: [Step] = []
        if let file {
            all.append(Step(symbol: "waveform", title: say("Original File"), detail: [file.codec.map(Self.name), Self.depth(file), file.sampleRate.map(Self.hertz), file.bitrate.map(Self.speed)].compactMap { $0 }.joined(separator: ", ")))
        }
        let way = LibraryStore.shared.way(to: track)
        if let origin = player.origin {
            let smaller = origin.kbps.map { say("Smaller version, \(Self.speed($0))") }
            switch origin.from {
            case .download: all.append(Step(symbol: "arrow.down.circle", title: say("Downloaded on This \(Platform.device)"), detail: smaller ?? say("In original quality")))
            case .kept: all.append(Step(symbol: "internaldrive", title: say("Loaded From \(way?.server ?? "")"), detail: [smaller ?? say("In original quality"), say("complete, needs no connection any more")].joined(separator: ", ")))
            case .server:
                let path: String? = way.map { $0.way == .home ? say("on your network") : $0.way == .away ? say("over the internet") : say("through Plex’s detour") }
                let speed = Bandwidth.kbps.map { say("\(($0 / 1000).formatted(.number.precision(.fractionLength($0 < 10_000 ? 1 : 0)))) Mbit/s measured") }
                all.append(Step(symbol: "antenna.radiowaves.left.and.right", title: say("Streamed From \(way?.server ?? "")"), detail: [smaller ?? say("In original quality"), path, way?.secure == true ? say("encrypted") : nil, speed].compactMap { $0 }.joined(separator: ", ")))
            }
        }
        if player.details.converted, player.origin?.kbps == nil { all.append(Step(symbol: "arrow.triangle.2.circlepath", title: say("Converted by the Server"), detail: "\(Self.name(player.details.codec)), \(Self.hertz(player.details.sampleRate))")) }
        var changes: [String] = []
        if Karaoke.shared.isOn { changes.append(say("Karaoke")) }
        if Equalizer.shared.isOn { changes.append(say("Equalizer: \(Equalizer.shared.current?.title ?? say("Your Own"))")) }
        if Loudness.isOn {
            let decibels = 20 * log10(Double(Loudness.factor(LibraryStore.shared.client?.cacheName(for: track))))
            changes.append(abs(decibels) < 0.05 ? say("Volume evened out") : say("Volume evened out by \(decibels.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always()))) dB"))
        }
        if player.details.mono { changes.append(say("Mono")) }
        all.append(Step(symbol: "slider.vertical.3", title: say("In \(AppInfo.name)"), detail: changes.isEmpty ? say("Nothing is changed") : changes.joined(separator: ", ")))
        if let output { all.append(Step(symbol: "hifispeaker", title: output.name, detail: output.rate > 0 ? say("Plays at \(Self.hertz(Int(output.rate)))") : "")) }
        return all
    }

    private var hearing: some View {
        let steps = steps
        return Block(title: "What You Hear") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: step.symbol).font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28).background(.white.opacity(0.14), in: .circle)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(step.title).font(.scaled(size: 13, weight: .semibold)).lineLimit(1)
                            if !step.detail.isEmpty { Text(step.detail).font(.scaled(size: 12)).foregroundStyle(.white.opacity(0.62)).monospacedDigit().fixedSize(horizontal: false, vertical: true).contentTransition(.opacity) }
                        }
                        .padding(.top, step.detail.isEmpty ? 6 : 0).padding(.bottom, i == steps.count - 1 ? 0 : 13)
                    }
                    // From one to the next, down to your ears.
                    .background(alignment: .topLeading) { if i < steps.count - 1 { Capsule().fill(.white.opacity(0.2)).frame(width: 1.5).padding(.top, 32).padding(.bottom, 4).padding(.leading, 13.25) } }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 3)
        }
    }

    // MARK: The file

    @ViewBuilder private func about(_ file: SongFacts.File?) -> some View {
        if let file {
            let name = LibraryStore.shared.client?.cacheName(for: track), loud = name.flatMap(Loudness.level).map(Double.init) ?? file.loudness
            Block(title: "File") {
                Line("Quality", Self.verdict(file))
                Line("Format", file.codec.map { codec in Self.name(codec) + (file.container.map { Self.name($0) != Self.name(codec) ? " (.\($0.lowercased()))" : "" } ?? "") })
                Line("Bit Depth", Self.depth(file))
                Line("Sample Rate", file.sampleRate.map(Self.hertz))
                Line("Channels", file.channels.map(Self.channels))
                Line("Bitrate", file.bitrate.map(Self.speed))
                Line("Size", file.size.map { $0.formatted(.byteCount(style: .file)) })
                Line("Loudness", loud.map { say("\($0.formatted(.number.precision(.fractionLength(1)))) LUFS") })
                if !file.server.isEmpty { Line("Server", file.server) }
                if let path = file.path {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Location").foregroundStyle(.white.opacity(0.6))
                        Text(path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.scaled(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// The same song somewhere else, or in another format.
    @ViewBuilder private var versions: some View {
        if let files = facts?.files, files.count > 1 {
            Block(title: "In \(files.count) Places") {
                ForEach(files) { file in
                    HStack(spacing: 9) {
                        Image(systemName: file.id == self.file?.id ? "checkmark.circle.fill" : "circle").font(.system(size: 13)).opacity(file.id == self.file?.id ? 1 : 0.35)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.server.isEmpty ? file.codec.map(Self.name) ?? "" : file.server).font(.scaled(size: 13, weight: .medium))
                            Text([file.codec.map(Self.name), Self.depth(file), file.sampleRate.map(Self.hertz), file.bitrate.map(Self.speed), file.size.map { $0.formatted(.byteCount(style: .file)) }].compactMap { $0 }.joined(separator: ", "))
                                .font(.scaled(size: 11.5)).foregroundStyle(.white.opacity(0.62)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: The song and you

    private var belongs: some View {
        let released = facts?.released ?? song.released
        return Block(title: "Song") {
            if !song.albumName.isEmpty { Line("Album", song.albumName) { nav.hideInfo(); nav.open(track) } }
            if let album = song.grandparentTitle, album != song.artistName { Line("Album Artist", album) }
            Line("Track", track.index.map { n in track.discNumber.map { $0 > 1 ? say("\(n) on disc \($0)") : "\(n)" } ?? "\(n)" })
            Line("Length", track.seconds > 0 ? Duration.seconds(track.seconds).formatted(.time(pattern: .minuteSecond)) : nil)
            Line("Released", released.flatMap(Self.day) ?? track.year.map(String.init))
            Line("Label", facts?.label)
            Line(facts?.genres.count ?? 0 > 1 ? "Genres" : "Genre", Self.few(facts?.genres ?? []) ?? track.genre)
            Line("Styles", Self.few(facts?.styles ?? []))
            Line("Moods", Self.few(facts?.moods ?? []))
            Line("Listeners Worldwide", song.listeners.flatMap { $0 > 0 ? $0.formatted(.number.notation(.compactName)) : nil })
        }
    }

    private var you: some View {
        let here = PlayHistory.shared.plays.filter { $0.track.ratingKey == track.ratingKey }.map(\.date)
        let last = [song.lastViewedAt.map { Date(timeIntervalSince1970: Double($0)) }, here.max()].compactMap { $0 }.max()
        return Block(title: "You and This Song") {
            if Extras.shared.ratings {
                HStack { Text(LibraryStore.shared.client?.usesHearts(track.ratingKey) == true ? "Favorite" : "Your Rating").foregroundStyle(.white.opacity(0.6)); Spacer(); Stars(item: track, size: 13) }.font(.scaled(size: 13)).frame(height: 18)
            }
            // The server counts a song a moment after it's over.
            let plays = max(song.plays ?? 0, here.count)
            Line("Played", plays > 0 ? playCount(plays) : say("Not yet"))
            Line("In viebTune", here.isEmpty || here.count == plays ? nil : playCount(here.count))
            Line("Last Played", last.map { $0.formatted(.relative(presentation: .named)) })
            Line("First in viebTune", here.count > 1 ? here.min().map(PartDate.day) : nil)
            Line("Added", song.addedAt.map { PartDate.day(Date(timeIntervalSince1970: Double($0))) })
        }
    }

    // MARK: In words

    static func name(_ codec: String) -> String {
        let known = ["vorbis": "Vorbis", "opus": "Opus", "wavpack": "WavPack", "wmav2": "WMA", "matroska": "Matroska", "ogg": "Ogg"]
        return known[codec.lowercased()] ?? codec.uppercased()
    }
    static func hertz(_ rate: Int) -> String { "\((Double(rate) / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz" }
    static func speed(_ kbps: Int) -> String { "\(kbps.formatted()) kbps" }
    static func channels(_ n: Int) -> String { switch n { case 1: say("Mono"); case 2: say("Stereo"); case 6: say("5.1 Surround"); case 8: say("7.1 Surround"); default: say("\(n) channels") } }
    /// Only lossless formats have one.
    static func depth(_ file: SongFacts.File) -> String? { file.bits.flatMap { $0 > 0 && SongFacts.File.isLossless(file.codec ?? file.container ?? "") ? say("\($0)-bit") : nil } }
    static func verdict(_ file: SongFacts.File) -> String {
        guard SongFacts.File.isLossless(file.codec ?? file.container ?? "") else { return say("Compressed") }
        return (file.bits ?? 16) > 16 || (file.sampleRate ?? 44_100) > 48_000 ? say("Hi-Res Lossless") : say("Lossless")
    }
    private static func few(_ tags: [String]) -> String? { tags.isEmpty ? nil : tags.prefix(4).joined(separator: ", ") }
    private static func day(_ text: String) -> String? {
        // The first of January mostly stands for "some time that year".
        if text.hasSuffix("-01-01") { return String(text.prefix(4)) }
        return PartDate.from(text).map(PartDate.day)
    }

    // MARK: Pieces

    private struct Block<Content: View>: View {
        let title: LocalizedStringKey
        @ViewBuilder let content: Content
        var body: some View {
            VStack(alignment: .leading, spacing: 9) {
                Text(title).font(.scaled(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.55)).accessibilityAddTraits(.isHeader)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.white.opacity(0.075), in: .rect(cornerRadius: 15, style: .continuous))
        }
    }

    /// Not there at all if nobody knows.
    private struct Line: View {
        let name: LocalizedStringKey, value: String?, action: (() -> Void)?
        init(_ name: LocalizedStringKey, _ value: String?, action: (() -> Void)? = nil) { self.name = name; self.value = value; self.action = action }
        var body: some View {
            if let value, !value.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(name).foregroundStyle(.white.opacity(0.6)).fixedSize()
                    Spacer(minLength: 0)
                    if let action { Button(action: action) { HStack(spacing: 4) { Text(value).lineLimit(2); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).opacity(0.6) }.contentShape(Rectangle()) }.buttonStyle(.plain) }
                    else { Text(value).multilineTextAlignment(.trailing).monospacedDigit().textSelection(.enabled) }
                }
                .font(.scaled(size: 13)).transition(.opacity)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Small capsules, the first one filled.
    private struct FlowingMarks: View {
        let marks: [String]
        var body: some View {
            HStack(spacing: 5) {
                ForEach(Array(marks.enumerated()), id: \.element) { i, mark in
                    Text(mark).font(.scaled(size: 11, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize()
                        .foregroundStyle(i == 0 ? .black.opacity(0.8) : .white)
                        .padding(.horizontal, 8).padding(.vertical, 3.5)
                        .background(.white.opacity(i == 0 ? 0.88 : 0.15), in: .capsule)
                }
            }
            .transition(.opacity)
        }
    }
}
