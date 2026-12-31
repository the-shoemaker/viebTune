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

/// Everything adjustable about lyrics. A small panel instead of a menu: it stays open, so you see every change behind it and can make a few in a row.
struct LyricsMenu: View {
    @State private var open = false
    /// Always below the button, which sits at the top.
    #if os(macOS)
    private static let edge = Edge.bottom
    #else
    private static let edge = Edge.top
    #endif

    var body: some View {
        Button("Lyrics Options", systemImage: "textformat.size") { Haptics.tap(); open.toggle() }
            .labelStyle(.iconOnly)
            .popover(isPresented: $open, arrowEdge: Self.edge) {
                LyricsOptions { open = false }.frame(width: 312).panelOverPlayer()
                    // The popover hands the keyboard to its first control, and the Mac paints a disc behind it.
                    .focusEffectDisabled()
            }
            #if os(macOS)
            // For pictures of it.
            .task { if AppInfo.isDemo, AppInfo.env["VIEBTUNE_SHOW"]?.contains("lyricsopen") == true { try? await Task.sleep(for: .seconds(3)); open = true } }
            #endif
    }
}

private struct LyricsOptions: View {
    let close: () -> Void
    @ObservedObject private var session = LyricsSession.shared
    @ObservedObject private var settings = LyricsSettings.shared
    private static let sizes = [0.8, 1.0, 1.25, 1.6]

    private var isSynced: Bool { session.lyrics?.isSynced == true }
    private var source: String? { session.lyrics.map { ["Local file", "File"].contains($0.sourceName) ? say("Your File") : $0.sourceName } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 10) {
                row("Text Size") {
                    choice(Self.sizes, $settings.scale, named: { [0.8: say("Small"), 1: say("Normal"), 1.25: say("Large")][$0] ?? say("Huge") }) { size in
                        Text(verbatim: "A").font(.system(size: 10 + CGFloat(Self.sizes.firstIndex(of: size) ?? 0) * 3, weight: .semibold))
                    }
                }
                row("Alignment") {
                    choice(LyricsAlignment.allCases, $settings.alignment, named: \.title) { Image(systemName: $0 == .leading ? "text.alignleft" : "text.aligncenter").font(.system(size: 13, weight: .medium)) }
                }
                row("Highlight") { choice(SyncMode.allCases, $settings.syncMode, named: \.title) { Text($0.short).font(.system(size: 12, weight: .medium)) } }
                row("Display") { choice(DisplayMode.allCases, $settings.displayMode, named: \.title) { Text($0.title).font(.system(size: 12, weight: .medium)) } }
                    .disabled(settings.syncOff).opacity(settings.syncOff ? 0.4 : 1)
                row("Timing") { timing }.disabled(!isSynced).opacity(isSynced ? 1 : 0.4)
            }
            .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 12)
            Divider().padding(.horizontal, 16)
            VStack(spacing: 0) {
                action("Search Again", "arrow.clockwise") { session.retry() }
                action("Choose File…", "folder") { session.importFile() }
                if session.hasLocalFile { action("Remove Your File", "trash") { session.removeLocalFile() } }
                #if os(macOS)
                action("Save Lyrics…", "square.and.arrow.down") { session.exportFile() }.disabled(source == nil)
                #endif
            }
            .padding(6)
            if let source {
                Text("Source: \(source)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 14)
            } else { Color.clear.frame(height: 4) }
        }
        .animation(.smooth(duration: 0.2), value: settings.syncOff)
    }

    private func row<Control: View>(_ title: LocalizedStringKey, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8).accessibilityHidden(true)
            Spacer(minLength: 0)
            control().frame(width: 184)
        }
        .frame(height: 30)
    }

    /// A few choices next to each other, the chosen one on a lighter ground that glides.
    private func choice<Value: Hashable, Face: View>(_ all: [Value], _ value: Binding<Value>, named: @escaping (Value) -> String, @ViewBuilder face: @escaping (Value) -> Face) -> some View {
        Choice(all: all, value: value, named: named, face: face)
    }

    private struct Choice<Value: Hashable, Face: View>: View {
        let all: [Value]
        @Binding var value: Value
        let named: (Value) -> String
        let face: (Value) -> Face
        var body: some View {
            let at = CGFloat(all.firstIndex(of: value) ?? 0), count = CGFloat(all.count)
            HStack(spacing: 0) {
                ForEach(all, id: \.self) { one in
                    Button { if value != one { Haptics.tick(); value = one } } label: {
                        face(one).foregroundStyle(value == one ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(named(one)).accessibilityLabel(named(one)).accessibilityAddTraits(value == one ? .isSelected : [])
                }
            }
            .background {
                GeometryReader { geo in
                    Capsule().fill(.primary.opacity(0.14)).frame(width: geo.size.width / count - 4, height: geo.size.height - 4)
                        .offset(x: geo.size.width / count * at + 2, y: 2)
                        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: at)
                }
            }
            .background(.primary.opacity(0.07), in: .capsule)
        }
    }

    /// Earlier, how much, later. Held down it goes on by itself. A press on the number takes it back.
    private var timing: some View {
        let offset = session.offset
        return HStack(spacing: 0) {
            step("minus", say("Lyrics Earlier")) { session.setOffset(session.offset - 0.1) }
            Button { Haptics.drop(); session.setOffset(0) } label: {
                HStack(spacing: 5) {
                    Text(verbatim: offset == 0 ? "0 s" : offset.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())) + " s")
                        .font(.system(size: 12, weight: .medium).monospacedDigit()).contentTransition(.numericText(value: offset))
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: offset == 0 ? 0 : nil).opacity(offset == 0 ? 0 : 1).scaleEffect(offset == 0 ? 0.5 : 1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(offset == 0).help("Reset Timing").accessibilityLabel("Reset Timing").accessibilityValue(Text(verbatim: "\(offset) s"))
            step("plus", say("Lyrics Later")) { session.setOffset(session.offset + 0.1) }
        }
        .background(.primary.opacity(0.07), in: .capsule)
        .animation(.snappy(duration: 0.2), value: offset)
    }

    private func step(_ symbol: String, _ label: String, _ change: @escaping () -> Void) -> some View {
        Step(symbol: symbol, change: change).help(label).accessibilityLabel(label)
    }

    /// Held down it goes on by itself.
    private struct Step: View {
        let symbol: String, change: () -> Void
        @State private var repeated = false

        var body: some View {
            Button { if !repeated { act() } } label: {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 40).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(Pressed { down in if down { repeated = false } } again: { repeated = true; act() })
        }
        private func act() { Haptics.tick(); change() }
    }

    private struct Pressed: ButtonStyle {
        let pressed: (Bool) -> Void, again: () -> Void
        func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, style: self) }
        private struct Face: View {
            let configuration: Configuration, style: Pressed
            var body: some View {
                configuration.label.background { Capsule().fill(.primary.opacity(configuration.isPressed ? 0.16 : 0)).padding(2) }
                    .animation(.easeOut(duration: configuration.isPressed ? 0 : 0.25), value: configuration.isPressed)
                    .onChange(of: configuration.isPressed) { style.pressed(configuration.isPressed) }
                    .task(id: configuration.isPressed) {
                        guard configuration.isPressed else { return }
                        try? await Task.sleep(for: .milliseconds(400))
                        while !Task.isCancelled { style.again(); try? await Task.sleep(for: .milliseconds(110)) }
                    }
            }
        }
    }

    /// These lead away from here, so the panel closes first.
    private func action(_ title: LocalizedStringKey, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Action(title: title, symbol: symbol) { Haptics.tap(); close(); Task { try? await Task.sleep(for: .milliseconds(Platform.name == "iOS" ? 350 : 60)); act() } }
    }

    private struct Action: View {
        let title: LocalizedStringKey, symbol: String, act: () -> Void
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        #if os(macOS)
        private let height: CGFloat = 28
        #else
        private let height: CGFloat = 42
        #endif
        var body: some View {
            Button(action: act) {
                HStack(spacing: 10) {
                    Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).frame(width: 20)
                    Text(title).font(.system(size: 13))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).frame(height: height)
                .background(.primary.opacity(hovering && isEnabled ? 0.09 : 0), in: .rect(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(isEnabled ? 1 : 0.4).onHover { hovering = $0 }
        }
    }
}
