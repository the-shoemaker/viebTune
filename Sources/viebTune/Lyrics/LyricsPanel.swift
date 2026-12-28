import SwiftUI

/// Lyrics in any size: picks the right view for the song and the settings. Always white text, so it needs a dark backdrop.
struct LyricsPanel: View {
    @ObservedObject private var session = LyricsSession.shared
    @ObservedObject private var settings = LyricsSettings.shared
    var topInset: CGFloat = 24
    var bottomInset: CGFloat = 24
    var padding: CGFloat = 24
    var maxFont: CGFloat = 44
    /// The size the lines are laid out for. While the room changes they only grow or shrink as a picture: new line breaks in every frame would flicker.
    @State private var settled: CGSize?
    @State private var breaking = false
    @State private var settling: Task<Void, Never>?

    private func font(_ width: CGFloat) -> CGFloat { min(max(width / 15, 19), maxFont) * settings.scale }

    private func changed(to new: CGSize) {
        guard new.width > 1, new.height > 1 else { return }
        settling?.cancel()
        guard let settled, abs(settled.width - new.width) > 0.5, !LyricsWindowState.shared.isLiveResizing else { self.settled = new; breaking = false; return }
        settling = Task {
            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled else { return }
            // Same letters in another width: the lines break elsewhere, which is done out of sight.
            if abs(font(settled.width) - font(new.width)) < 0.5 {
                withAnimation(.easeOut(duration: 0.14)) { breaking = true }
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard !Task.isCancelled else { return }
            self.settled = new
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { breaking = false }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let room = settled ?? geo.size
            let font = font(room.width), scale = self.font(geo.size.width) / max(font, 1)
            let side = settings.alignment == .center ? 0.5 : 0.0
            let layout = LyricsLayout(fontSize: font, topInset: topInset, bottomInset: bottomInset, horizontalPadding: padding, textShadow: 0)
            ZStack {
                switch session.state {
                case .nothingPlaying: message("quote.bubble", say("Nothing Playing"), nil)
                case .loading:
                    // Only if it takes a while: most songs have theirs right away.
                    ProgressView().controlSize(.regular).tint(.white).transition(.asymmetric(insertion: .opacity.animation(.easeIn(duration: 0.3).delay(0.7)), removal: .opacity.animation(.easeOut(duration: 0.15))))
                case .notFound: notFound
                case .off: off
                case .found:
                    if let lyrics = session.lyrics { content(lyrics, layout: layout).id(session.songKey).transition(.asymmetric(insertion: .opacity, removal: .identity)) }
                }
            }
            .animation(LyricsSettings.swing, value: settings.alignment)
            .animation(LyricsSettings.motion, value: settings.scale)
            .opacity(session.leavingAt == nil ? 1 : 0)
            .animation(session.leavingAt == nil ? nil : .easeOut(duration: 0.24), value: session.leavingAt == nil)
            .frame(width: room.width, height: room.height)
            .scaleEffect(scale, anchor: UnitPoint(x: side, y: 0.42))
            .opacity(breaking ? 0 : 1)
            .frame(width: geo.size.width, height: geo.size.height, alignment: side == 0 ? .leading : .center)
            .onChange(of: geo.size, initial: true) { changed(to: geo.size) }
            .animation(.easeInOut(duration: 0.35), value: session.state)
        }
        .environmentObject(session)
        .environmentObject(settings)
        .environmentObject(LyricsWindowState.shared)
        .environment(\.colorScheme, .dark)
        .overlay(alignment: .bottom) {
            let shows = !session.following && session.leavingAt == nil && session.lyrics?.isSynced == true && !settings.syncOff
            // Always in its place, so it can only come out of itself and never slides in from somewhere.
            Button("Resync", systemImage: "arrow.trianglehead.2.clockwise") { Haptics.drop(); session.resync() }
                .buttonStyle(.glass)
                .blur(radius: shows ? 0 : 9)
                .scaleEffect(shows ? 1 : 0.82)
                .opacity(shows ? 1 : 0)
                .animation(shows ? .smooth(duration: 0.5) : .smooth(duration: 0.35), value: shows)
                .allowsHitTesting(shows)
                .accessibilityHidden(!shows)
                .padding(.bottom, bottomInset + 12)
        }
        #if os(iOS)
        .fileImporter(isPresented: $session.importing, allowedContentTypes: [.text, .xml, .data]) { result in
            guard let url = try? result.get(), url.startAccessingSecurityScopedResource() else { return }
            defer { url.stopAccessingSecurityScopedResource() }
            session.use(url)
        }
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.isFileURL else { return false }
            session.use(url)
            return true
        }
    }

    @ViewBuilder
    private func content(_ lyrics: Lyrics, layout: LyricsLayout) -> some View {
        if lyrics.instrumental {
            message("pianokeys", say("Instrumental"), nil)
        } else if !lyrics.isSynced || settings.syncOff {
            PlainLyricsView(lyrics: lyrics, layout: layout, unsyncedSource: !lyrics.isSynced)
        } else if settings.displayMode == .karaoke {
            KaraokeLyricsView(lyrics: lyrics, layout: layout)
        } else {
            SyncedLyricsView(lyrics: lyrics, layout: layout)
        }
    }

    private func message(_ symbol: String, _ title: String, _ detail: String?) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 30, weight: .light))
            Text(title).font(.title3.weight(.semibold))
            if let detail { Text(detail).font(.callout).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center) }
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(24)
    }

    private var off: some View {
        VStack(spacing: 14) {
            message("quote.bubble", say("Look Up Lyrics Online?"), say("Title, artist, album and length of the songs you play or download are sent to \(LyricsProvider.places). Nothing else goes along."))
            HStack {
                Button("Look Up Lyrics") { session.turnOn() }
                Button("Choose File…") { session.importFile() }
            }
            .buttonStyle(.glass)
        }
    }

    private var notFound: some View {
        VStack(spacing: 14) {
            message("quote.bubble", say("No Lyrics Found"), Platform.name == "iOS" ? say("You can also open a lyrics file.") : say("You can also drop a lyrics file here."))
            HStack {
                Button("Search Again") { session.retry() }
                Button("Choose File…") { session.importFile() }
            }
            .buttonStyle(.glass)
        }
    }
}

/// Everything adjustable about lyrics, in one menu.
/// The session changes with every line, and an open menu loses its highlight whenever it's rebuilt. So the menu itself only gets what it shows.
struct LyricsMenu: View {
    @ObservedObject private var session = LyricsSession.shared

    var body: some View {
        Options(offset: session.offset, isSynced: session.lyrics?.isSynced == true, hasLocalFile: session.hasLocalFile, source: session.lyrics?.sourceName)
            .equatable()
    }

    private struct Options: View, Equatable {
        let offset: Double, isSynced: Bool, hasLocalFile: Bool, source: String?
        @ObservedObject private var settings = LyricsSettings.shared
        private var session: LyricsSession { .shared }

        init(offset: Double, isSynced: Bool, hasLocalFile: Bool, source: String?) {
            self.offset = offset; self.isSynced = isSynced; self.hasLocalFile = hasLocalFile; self.source = source
        }

        nonisolated static func == (a: Options, b: Options) -> Bool {
            a.offset == b.offset && a.isSynced == b.isSynced && a.hasLocalFile == b.hasLocalFile && a.source == b.source
        }

        var body: some View {
            Menu("Lyrics Options", systemImage: "textformat.size") {
                Picker("Highlight", selection: $settings.syncMode) { ForEach(SyncMode.allCases) { Text($0.title).tag($0) } }
                Picker("Display", selection: $settings.displayMode) { ForEach(DisplayMode.allCases) { Text($0.title).tag($0) } }
                Picker("Alignment", selection: $settings.alignment) { ForEach(LyricsAlignment.allCases) { Text($0.title).tag($0) } }
                Picker("Text Size", selection: $settings.scale) {
                    Text("Small").tag(0.8); Text("Normal").tag(1.0); Text("Large").tag(1.25); Text("Huge").tag(1.6)
                }
                Section(offset == 0 ? say("Timing") : say("Timing") + String(format: " (%+.1f s)", offset)) {
                    Button("Lyrics Earlier") { session.setOffset(offset - 0.2) }
                    Button("Lyrics Later") { session.setOffset(offset + 0.2) }
                    Button("Reset Timing") { session.setOffset(0) }.disabled(offset == 0)
                }
                .disabled(!isSynced)
                Divider()
                Button("Search Again") { session.retry() }
                Button("Choose File…") { session.importFile() }
                if hasLocalFile { Button("Remove Your File") { session.removeLocalFile() } }
                #if os(macOS)
                Button("Save Lyrics…") { session.exportFile() }.disabled(source == nil)
                #endif
                if let source { Text("Source: \(source == "Local file" || source == "File" ? say("Local file") : source)") }
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
        }
    }
}
