import SwiftUI
#if os(macOS)
import AppKit
#endif

struct EdgeFadeMask: View {
    var topClear: CGFloat
    var topFade: CGFloat
    var bottomClear: CGFloat
    var bottomFade: CGFloat

    var body: some View {
        GeometryReader { geo in
            let h = max(geo.size.height, 1)
            LinearGradient(stops: stops(height: h), startPoint: .top, endPoint: .bottom)
        }
    }

    private func stops(height h: CGFloat) -> [Gradient.Stop] {
        // Never let the two fades overlap on tiny windows.
        let budget = h * 0.48
        let tClear = min(topClear, budget * 0.6), tFade = min(topFade, budget - tClear)
        let bClear = min(bottomClear, budget * 0.6), bFade = min(bottomFade, budget - bClear)
        var stops: [Gradient.Stop] = [.init(color: .clear, location: 0)]
        let samples = 18
        // Starts and ends without an edge the eye could catch.
        func ease(_ x: CGFloat) -> CGFloat { x * x * x * (x * (x * 6 - 15) + 10) }
        for i in 0...samples {
            let x = CGFloat(i) / CGFloat(samples)
            stops.append(.init(color: .black.opacity(ease(x)), location: (tClear + tFade * x) / h))
        }
        for i in 0...samples {
            let x = CGFloat(i) / CGFloat(samples)
            stops.append(.init(color: .black.opacity(1 - ease(x)), location: (h - bClear - bFade + bFade * x) / h))
        }
        // Without a fade below, it goes right up to the edge.
        if bottomClear + bottomFade <= 0 { return Array(stops.prefix(samples + 2)) }
        stops.append(.init(color: .clear, location: 1))
        return stops
    }
}

struct LyricsLayout {
    var fontSize: CGFloat
    var topInset: CGFloat
    var bottomInset: CGFloat
    var horizontalPadding: CGFloat
    var textShadow: Double
}

/// Where rows sit inside the viewport. A plain reference box: updating it never re-renders anything.
final class RowPositions {
    var frames: [Int: CGRect] = [:]
}

#if os(macOS)
/// For the development checks: what the event monitor would have been told.
@MainActor enum LyricsWheel { static var pretend: ((NSEvent) -> Void)? }
#endif

#if os(macOS)
/// Knows where the lyrics are in the window. Asking whether the pointer has entered them isn't enough: if it's already there when they open,
/// nobody tells, and scrolling would be taken for nothing and undone.
private struct Ground: NSViewRepresentable {
    final class Place { weak var view: NSView?
        @MainActor func has(_ event: NSEvent) -> Bool {
            guard let view, let window = view.window, event.window === window else { return false }
            return view.bounds.contains(view.convert(event.locationInWindow, from: nil))
        }
    }
    final class Plain: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
    let place: Place
    func makeNSView(context: Context) -> Plain { let view = Plain(); place.view = view; return view }
    func updateNSView(_ view: Plain, context: Context) { place.view = view }
}
#endif

/// Synced lyrics, scroll mode: centred, scrollable, follows playback.
struct SyncedLyricsView: View {
    @EnvironmentObject private var model: LyricsSession
    @EnvironmentObject private var settings: LyricsSettings
    @EnvironmentObject private var windowState: LyricsWindowState
    let lyrics: Lyrics
    let layout: LyricsLayout

    @State private var scrollMonitor: Any?
    #if os(macOS)
    @State private var ground = Ground.Place()
    #endif
    @State private var positioned = false
    @State private var positions = RowPositions()
    @State private var lastUserScroll = Date.distantPast
    /// You scrolled back (to lines already sung): don't pull you away, wait for Resync.
    @State private var scrolledBack = false
    @State private var lastSize: CGSize?
    @State private var appearedAt = Date()

    private var wordMode: Bool { lyrics.hasWordTiming && settings.syncMode == .word }
    /// Reading line as a fraction of the usable height.
    private let readingFraction: CGFloat = 0.42

    var body: some View {
        GeometryReader { geo in
            let rows = model.rows
            let active = model.activeRow
            let spacing = layout.fontSize * 0.62
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    // Lazy: only the lines near the viewport exist, so resizing and scrolling stay cheap.
                    LazyVStack(alignment: .leading, spacing: spacing) {
                        Color.clear.frame(height: geo.size.height * 0.5)
                        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                            rowView(row, index: index, active: active)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("lyricsViewport")) } action: { frame in
                                    positions.frames[index] = frame
                                    if index == model.activeRow { maybePickUp(frame: frame, size: geo.size) }
                                }
                                // The margin belongs to the row: scrolling to a narrower one would also move sideways.
                                .padding(.horizontal, layout.horizontalPadding)
                                .frame(width: geo.size.width, alignment: .leading)
                                .id(index)
                        }
                        Color.clear.frame(height: geo.size.height * 0.6)
                    }
                }
                .coordinateSpace(name: "lyricsViewport")
                #if os(macOS)
                .background { Ground(place: ground) }
                #endif
                .scrollContentBackground(.hidden)
                #if os(iOS)
                // Touch: a drag means "I want to look around".
                .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { userScrolled(back: $0.translation.height > 0) })
                #endif
                .onAppear {
                    installScrollMonitor()
                    appearedAt = Date()
                    // Position first (after the lazy layout exists), again once the real line heights are
                    // known, then fade in: no visible jump.
                    DispatchQueue.main.async {
                        scroll(proxy, size: geo.size, animated: false)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            scroll(proxy, size: lastSize ?? geo.size, animated: false)
                            withAnimation(.easeOut(duration: 0.24)) { positioned = true }
                        }
                    }
                }
                .onDisappear { removeScrollMonitor() }
                // One trigger for "where should we be": line changes and resyncs never start two competing animations.
                .onChange(of: ScrollTarget(row: active, following: model.following)) { old, new in
                    guard new.following else {
                        // Scrolled away: once the song reaches the spot you're looking at, follow again.
                        if let frame = positions.frames[new.row] { maybePickUp(frame: frame, size: geo.size) }
                        return
                    }
                    // Leaving an instrumental break: a slower, softer glide into the first line.
                    let fromGap: Bool = {
                        guard model.rows.indices.contains(old.row) else { return old.row < 0 }
                        if case .gap = model.rows[old.row] { return true }
                        return false
                    }()
                    // Right after the lyrics appear (song start, players settling their position): jump, don't glide,
                    // so there's no scrolling down and back up while things settle.
                    let settling = Date().timeIntervalSince(appearedAt) < 1.2
                    scroll(proxy, size: geo.size, animated: !windowState.isLiveResizing && !settling, gentle: fromGap)
                }
                .onChange(of: geo.size, initial: true) { _, size in
                    lastSize = size
                    scroll(proxy, size: size, animated: false)
                    // Again when the lines have their new heights, or it ends up beside the right place.
                    Task { for wait in [40, 120] { try? await Task.sleep(for: .milliseconds(wait)); if lastSize == size { scroll(proxy, size: size, animated: false) } } }
                }
                .onChange(of: model.following) { _, following in if following { scrolledBack = false } }
                // Other letters, same place: what you're reading stays at its height while everything around it grows.
                .onChange(of: settings.scale) {
                    let target = model.following ? min(max(active, 0), rows.count - 1) : rowAtReadingLine(size: geo.size) ?? 0
                    guard rows.indices.contains(target) else { return }
                    withAnimation(LyricsSettings.motion) { proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: anchor(for: geo.size))) }
                }
            }
        }
        .mask(EdgeFadeMask(topClear: max(0, layout.topInset - 26), topFade: layout.fontSize * 4.6, bottomClear: max(0, layout.bottomInset - 26), bottomFade: layout.fontSize * 4.8))
        .opacity(positioned ? 1 : 0)
    }

    private func anchor(for size: CGSize) -> CGFloat {
        let usable = max(size.height - layout.topInset - layout.bottomInset, 1)
        return (layout.topInset + usable * readingFraction) / max(size.height, 1)
    }

    /// Puts the active row at the reading line.
    private func scroll(_ proxy: ScrollViewProxy, size: CGSize, animated: Bool, gentle: Bool = false) {
        guard model.following, !model.rows.isEmpty else { return }
        let target = min(max(model.activeRow, 0), model.rows.count - 1)
        let anchor = UnitPoint(x: 0.5, y: anchor(for: size))
        if animated {
            // Slow, critically damped glide: no overshoot, no rush.
            withAnimation(gentle ? .easeInOut(duration: 1.3) : .spring(response: 0.9, dampingFraction: 1.0)) {
                proxy.scrollTo(target, anchor: anchor)
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { proxy.scrollTo(target, anchor: anchor) }
        }
    }

    /// The row sitting at the reading line right now (from the last known positions of visible rows).
    private func rowAtReadingLine(size: CGSize) -> Int? {
        let y = anchor(for: size) * size.height
        let visible = positions.frames.filter { $0.value.maxY > 0 && $0.value.minY < size.height }
        return visible.filter { $0.value.minY <= y }.max { $0.value.minY < $1.value.minY }?.key
            ?? visible.min { $0.value.minY < $1.value.minY }?.key
    }

    /// You scrolled ahead and the song reached the spot you're looking at (or passed it): follow again, smoothly.
    /// Works for any distance: as soon as the line being sung is at or below the reading line.
    private func maybePickUp(frame: CGRect, size: CGSize) {
        guard !model.following, !scrolledBack, Date().timeIntervalSince(lastUserScroll) > 0.9 else { return }
        // Only trust positions of rows that are actually on screen.
        guard frame.maxY > 0, frame.minY < size.height else { return }
        let a = anchor(for: size)
        let followedY = a * size.height - a * frame.height
        if frame.minY >= followedY - layout.fontSize * 0.6 {
            model.following = true
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func rowView(_ row: LyricsRow, index: Int, active: Int) -> some View {
        let distance = index - active
        let isActive = distance == 0
        switch row {
        case .line(let line):
            LineHover(rest: restOpacity(distance: distance)) { rest in
                LyricLineView(line: line, isActive: isActive, wordMode: wordMode, fontSize: layout.fontSize,
                              alignment: lineAlignment(line, lyrics: lyrics, settings: settings), textShadow: layout.textShadow, rest: rest,
                              duetInset: lyrics.hasDuet ? layout.fontSize * 2.4 : 0)
            }
                .blur(radius: rowBlur(distance: distance))
                .animation(isActive ? .easeOut(duration: 0.3) : .easeInOut(duration: 1.1), value: isActive)
                .animation(.easeInOut(duration: 0.9), value: distance)
                .animation(.easeInOut(duration: 0.5), value: model.following)
                .onTapGesture { model.seek(toLine: line.id) }
                .accessibilityElement(children: .ignore).accessibilityLabel(line.text)
                .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton).accessibilityHint("Plays from here")
                .accessibilityAction { model.seek(toLine: line.id) }
        case .gap(_, let start, let end):
            // Always laid out (dim when inactive), so nothing pops in and pushes lines around.
            GapView(start: start, end: end, isActive: isActive, fontSize: layout.fontSize, alignment: settings.alignment)
                .opacity(rowOpacity(distance: distance))
                .blur(radius: rowBlur(distance: distance))
                .animation(isActive ? .easeOut(duration: 0.3) : .easeInOut(duration: 1.1), value: isActive)
                .animation(.easeInOut(duration: 0.9), value: distance)
                .animation(.easeInOut(duration: 0.5), value: model.following)
        }
    }

    /// What a line fades to once it's sung. The one being sung keeps what it had, so nothing jumps when it lights up.
    private func restOpacity(distance: Int) -> Double { distance == 0 ? 0.36 : rowOpacity(distance: distance) }

    private func rowOpacity(distance: Int) -> Double {
        // During instrumental breaks the next line is shown brighter so you can get ready.
        if distance == 0 { return 1 }
        if distance == 1 && model.activeRowIsGap { return 0.62 }
        // While you look around, every line is equally readable.
        guard model.following else { return 0.36 }
        // Lines further from the one being sung step down gently, so the edges fade instead of stopping.
        let steps = Double(min(abs(distance), 5) - 1)
        return 0.36 * pow(0.78, steps)
    }

    /// A soft depth blur that grows with the distance from the line being sung (none while you scroll).
    private func rowBlur(distance: Int) -> CGFloat {
        guard model.following, abs(distance) >= 2 else { return 0 }
        let steps = CGFloat(min(abs(distance), 6) - 1)
        return min(steps * 1.1, 4.5) * layout.fontSize / 32
    }

    // MARK: Manual scrolling

    /// Native scrolling; we only notice that the user took over and stop following.
    private func installScrollMonitor() {
        #if os(macOS)
        removeScrollMonitor()
        if AppInfo.isDemo { LyricsWheel.pretend = { userScrolled(back: $0.scrollingDeltaY > 0) } }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            // Only scrolling over the lyrics window means "I want to look around" (not LyricsSettings, popovers…).
            if abs(event.scrollingDeltaY) > 0.5, ground.has(event) {
                userScrolled(back: event.scrollingDeltaY > 0)
            }
            return event
        }
        #endif
    }

    private func userScrolled(back: Bool) {
        lastUserScroll = Date()
        if model.following { model.following = false }
        // Looking at lines before the one being sung = reading back; ahead = waiting for the song.
        if let size = lastSize, let viewRow = rowAtReadingLine(size: size) {
            // Going back counts from the first moment, or a short look back would be pulled away again.
            scrolledBack = viewRow < model.activeRow || (back && viewRow <= model.activeRow)
        }
    }

    private func removeScrollMonitor() {
        #if os(macOS)
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        #endif
        scrollMonitor = nil
    }
}

/// Duets: the lead singer on the left, the other voice on the right, together centred,
/// whatever the alignment setting is. Everything else follows the setting.
@MainActor func lineAlignment(_ line: LyricLine, lyrics: Lyrics, settings: LyricsSettings) -> HorizontalAlignment {
    voiceAlignment(line.voice, duet: lyrics.hasDuet, settings: settings)
}

@MainActor func voiceAlignment(_ voice: LyricVoice, duet: Bool, settings: LyricsSettings) -> HorizontalAlignment {
    if duet {
        switch voice {
        case .primary: return .leading
        case .secondary: return .trailing
        case .together: return .center
        }
    }
    return settings.alignment == .center ? .center : .leading
}

// MARK: - Karaoke

/// Karaoke: just two lines, big and centred: the one being sung on top, the next one below.
/// When the next line starts, it glides up into the top place while the finished line fades out,
/// and the line after it fades in underneath. Nothing else on screen.
struct KaraokeLyricsView: View {
    @EnvironmentObject private var model: LyricsSession
    @EnvironmentObject private var settings: LyricsSettings
    let lyrics: Lyrics
    let layout: LyricsLayout

    private var wordMode: Bool { lyrics.hasWordTiming && settings.syncMode == .word }

    var body: some View {
        let rows = model.rows
        let active = model.activeRow
        let first = max(active, 0)
        let shown = [first, first + 1].filter { rows.indices.contains($0) }
        let gap = layout.fontSize * 0.7
        GeometryReader { geo in
            let usable = max(geo.size.height - layout.topInset - layout.bottomInset, 1)
            let place = (usable - gap) / 2
            // Absolute places (no stack layout): a line moving between them travels in one straight glide,
            // and lines fading in or out never push anything around.
            ZStack(alignment: .top) {
                ForEach(shown, id: \.self) { index in
                    let onTop = index == first
                    // Shrink / grow around the text itself (its edge facing the other line, its own side).
                    let lead = settings.alignment == .leading && !lyrics.hasDuet
                    let anchor: UnitPoint = onTop ? (lead ? .bottomLeading : .bottom) : (lead ? .topLeading : .top)
                    rowView(rows[index], index: index, active: active)
                        .frame(maxWidth: .infinity)
                        // Top place grows upwards from the middle, bottom place downwards: wrapping never shifts the other line.
                        .frame(height: place, alignment: onTop ? .bottom : .top)
                        .offset(y: onTop ? 0 : place + gap)
                        // Only the continuing line moves. The finished line fades out quickly and shrinks a little,
                        // right where it is; the new line grows in from the middle once the move has settled.
                        // Works both ways: stepping back (↑) runs the same motion in reverse.
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: anchor))
                                .animation(.easeOut(duration: 0.5).delay(0.55)),
                            removal: .opacity.combined(with: .scale(scale: 0.96, anchor: anchor))
                                .animation(.easeOut(duration: 0.14))))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, layout.horizontalPadding)
            .padding(.top, layout.topInset)
            .padding(.bottom, layout.bottomInset)
            // The move starts just after the old line is gone, and settles with a long, soft ease-out.
            .animation(.timingCurve(0.35, 0, 0.1, 1, duration: 0.65).delay(0.08), value: first)
        }
    }

    @ViewBuilder
    private func rowView(_ row: LyricsRow, index: Int, active: Int) -> some View {
        let isActive = index == active
        switch row {
        case .line(let line):
            LyricLineView(line: line, isActive: isActive, wordMode: wordMode, fontSize: layout.fontSize,
                          // The waiting line is readable but clearly next; brighter during a break so you can get ready.
                          alignment: lineAlignment(line, lyrics: lyrics, settings: settings), textShadow: layout.textShadow, rest: !isActive && model.activeRowIsGap ? 0.7 : 0.45,
                          duetInset: lyrics.hasDuet ? layout.fontSize * 2 : 0)
                .animation(.easeOut(duration: 0.25), value: isActive)
                .contentShape(Rectangle())
                .onTapGesture { model.seek(toLine: line.id) }
                .accessibilityElement(children: .ignore).accessibilityLabel(line.text)
                .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton).accessibilityHint("Plays from here")
                .accessibilityAction { model.seek(toLine: line.id) }
        case .gap(_, let start, let end):
            GapView(start: start, end: end, isActive: isActive, fontSize: layout.fontSize, alignment: settings.alignment)
                .opacity(isActive ? 1 : 0.4)
        }
    }
}

private struct ScrollTarget: Equatable {
    let row: Int
    let following: Bool
}

// MARK: - Line

struct LyricLineView: View {
    let line: LyricLine
    let isActive: Bool
    let wordMode: Bool
    let fontSize: CGFloat
    let alignment: HorizontalAlignment
    let textShadow: Double
    /// How bright it is while it isn't being sung.
    var rest = 1.0
    /// Duets: lines keep away from the other singer's side, so left / right reads at a glance.
    var duetInset: CGFloat = 0

    private var frameAlignment: Alignment {
        switch alignment {
        case .leading: .leading
        case .trailing: .trailing
        default: .center
        }
    }

    private var textAlignment: TextAlignment {
        switch alignment {
        case .leading: .leading
        case .trailing: .trailing
        default: .center
        }
    }

    var body: some View {
        Ink(line: line, words: wordMode && line.hasWords, glow: isActive ? 1 : 0, rest: rest, fontSize: fontSize, alignment: alignment, textAlignment: textAlignment)
            .padding(alignment == .trailing ? .leading : .trailing, alignment == .center ? 0 : duetInset)
            .frame(maxWidth: .infinity, alignment: frameAlignment)
            .modifier(OptionalShadow(opacity: textShadow, radius: fontSize * 0.25))
    }
}

/// The letters of a line. They are set once and stay exactly where they are; being sung only changes how brightly each one is painted.
/// (Coloured letter by letter, they were set anew in every frame: without the kerning between them a full line got wider and broke elsewhere.)
private struct Ink: View, Animatable {
    @EnvironmentObject private var model: LyricsSession
    @EnvironmentObject private var windowState: LyricsWindowState
    @State private var flight = Flight()
    @State private var flightBehind = Flight()
    let line: LyricLine
    let words: Bool
    /// From resting (0) to being sung (1), gliding.
    var glow: Double
    /// How bright the line is while it rests.
    var rest: Double
    /// Size and side as they are on the way to a new setting.
    var look: Setting
    let fontSize: CGFloat
    let alignment: HorizontalAlignment
    let textAlignment: TextAlignment

    init(line: LyricLine, words: Bool, glow: Double, rest: Double, fontSize: CGFloat, alignment: HorizontalAlignment, textAlignment: TextAlignment) {
        self.line = line; self.words = words; self.glow = glow; self.rest = rest
        self.fontSize = fontSize; self.alignment = alignment; self.textAlignment = textAlignment
        look = Setting(size: fontSize, side: alignment == .leading ? 0 : alignment == .trailing ? 1 : 0.5)
    }

    nonisolated var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(glow, rest), .init(look.size, look.side)) }
        set { glow = newValue.first.first; rest = newValue.first.second; look = Setting(size: newValue.second.first, side: newValue.second.second) }
    }

    var body: some View {
        let sweeping = words && glow > 0
        let goal = Setting(size: fontSize, side: alignment == .leading ? 0 : alignment == .trailing ? 1 : 0.5)
        let main = words ? Self.marked(line.words.map(\.text)) : Self.marked(Self.pieces(line.text))
        let behind = line.background.map { Self.marked(line.backgroundWords.isEmpty || !words ? Self.pieces($0) : line.backgroundWords.map(\.text)) }
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !sweeping || !model.isPlaying || !windowState.isVisible)) { context in
            let time = sweeping ? model.lyricsTime(at: context.date) : 0
            VStack(alignment: alignment, spacing: fontSize * 0.16) {
                main.font(.system(size: fontSize, weight: .bold))
                    .lineSpacing(fontSize * 0.06)
                    .textRenderer(Light(words: words ? line.words : [], time: time, glow: glow, rest: rest, dim: 0.3, lit: 1, look: look, goal: goal, flight: flight))
                    .fixedSize(horizontal: false, vertical: true)
                if let behind {
                    behind.font(.system(size: fontSize * 0.6, weight: .semibold))
                        .textRenderer(Light(words: words ? line.backgroundWords : [], time: time, glow: glow, rest: rest * 0.75, dim: 0.25, lit: 0.85, look: look, goal: goal, flight: flightBehind))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(textAlignment)
            .foregroundStyle(.white)
        }
    }

    private static func marked(_ words: [String]) -> Text {
        words.enumerated().reduce(Text(verbatim: "")) { all, word in Text("\(all)\(Text(verbatim: word.element).customAttribute(WordMark(index: word.offset)))") }
    }

    /// Where a line may break: after each space, and between the characters of scripts that don't use any.
    private static func pieces(_ text: String) -> [String] {
        var all: [String] = [], run = ""
        for letter in text {
            run.append(letter)
            if letter.isWhitespace || letter.unicodeScalars.first!.value > 0x2E7F { all.append(run); run = "" }
        }
        return run.isEmpty ? all : all + [run]
    }
}

private struct WordMark: TextAttribute { let index: Int }

/// How the lines are set: the size of the letters, and where they lean (0 left, 1 right).
private struct Setting: Equatable { var size: Double, side: Double }

/// Where every word was last painted. After a change of size or side each one glides from there to its new place,
/// even into another line, instead of the whole text jumping.
private final class Flight: @unchecked Sendable {
    struct Spot { var corner: CGPoint, size: Double, line: Int }
    private let lock = NSLock()
    private var painted: [Int: Spot] = [:], from: [Int: Spot] = [:]
    private var start: Setting?, goal: Setting?

    /// How far along the way (1 = there), and where the words came from.
    func leg(now: Setting, to goal: Setting) -> (share: Double, from: [Int: Spot]) {
        lock.lock(); defer { lock.unlock() }
        if self.goal != goal { from = painted; start = now; self.goal = goal }
        guard let start, start != goal, !from.isEmpty else { return (1, [:]) }
        let share = abs(goal.size - start.size) > 0.01 ? (now.size - start.size) / (goal.size - start.size)
            : goal.side != start.side ? (now.side - start.side) / (goal.side - start.side) : 1
        return (share, from)
    }
    func note(_ spots: [Int: Spot]) { lock.lock(); painted = spots; lock.unlock() }
}

/// Paints each letter as brightly as it should be right now. The light runs softly through every word.
private struct Light: TextRenderer {
    let words: [LyricWord]
    let time: Double, glow: Double, rest: Double, dim: Double, lit: Double
    let look: Setting, goal: Setting
    let flight: Flight

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let (share, from) = flight.leg(now: look, to: goal)
        var spots: [Int: Flight.Spot] = [:], parts: [Int: Int] = [:]
        for (number, line) in layout.enumerated() {
            for run in line {
                var context = context
                let index = run[WordMark.self]?.index, place = run.typographicBounds.rect
                if let index {
                    // A word can be spread over two lines.
                    let part = parts[index, default: 0]; parts[index] = part + 1
                    let key = index * 16 + part
                    var spot = Flight.Spot(corner: place.origin, size: goal.size, line: number)
                    if share != 1, !from.isEmpty {
                        if let old = from[key] {
                            spot = .init(corner: CGPoint(x: old.corner.x + (place.minX - old.corner.x) * share, y: old.corner.y + (place.minY - old.corner.y) * share), size: old.size + (goal.size - old.size) * share, line: share < 0.5 ? old.line : number)
                            // Into another line it crosses other words: out of sight.
                            if old.line != number { context.opacity = pow(abs(min(max(share, 0), 1) * 2 - 1), 1.5) }
                            let scale = spot.size / goal.size
                            context.translateBy(x: spot.corner.x, y: spot.corner.y)
                            context.scaleBy(x: scale, y: scale)
                            context.translateBy(x: -place.minX, y: -place.minY)
                        } else { context.opacity = min(max(share, 0), 1) }
                    }
                    spots[key] = spot
                }
                let seen = context.opacity
                guard glow > 0, let word = index.flatMap({ words.indices.contains($0) ? words[$0] : nil }) else {
                    context.opacity = seen * (rest + ((words.isEmpty ? lit : dim) - rest) * glow)
                    context.draw(run)
                    continue
                }
                let length = max(word.end - word.start, 0.06), fade = max(length / Double(max(run.count, 1)) * 2.2, 0.08)
                let isBackwards = run.layoutDirection == .rightToLeft
                for letter in run {
                    let offset = letter.typographicBounds.rect.minX - place.minX, along = place.width > 0 ? offset / place.width : 0
                    let x = min(max((time - word.start - length * (isBackwards ? 1 - along : along)) / fade, 0), 1)
                    let sung = dim + (lit - dim) * x * x * (3 - 2 * x)
                    var paint = context
                    paint.opacity = seen * (rest + (sung - rest) * glow)
                    paint.draw(letter)
                }
            }
        }
        flight.note(spots)
    }
}

/// Hovering a line brightens it (and shows a hand) so a click-to-jump is obvious.
private struct LineHover<Content: View>: View {
    let rest: Double
    @ViewBuilder let content: (Double) -> Content
    @State private var hovering = false

    var body: some View {
        content(hovering ? min(rest + 0.35, 0.85) : rest)
            .contentShape(Rectangle())
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
                #if os(macOS)
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                #endif
            }
    }
}

private struct OptionalShadow: ViewModifier {
    let opacity: Double
    let radius: CGFloat
    func body(content: Content) -> some View {
        if opacity > 0.01 { content.shadow(color: .black.opacity(opacity), radius: radius) } else { content }
    }
}

// MARK: - Instrumental gap

struct GapView: View {
    @EnvironmentObject private var model: LyricsSession
    @EnvironmentObject private var windowState: LyricsWindowState
    let start: Double
    let end: Double
    let isActive: Bool
    let fontSize: CGFloat
    let alignment: LyricsAlignment

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isActive || !model.isPlaying || !windowState.isVisible)) { context in
            let time = model.lyricsTime(at: context.date)
            let length = max(end - start, 0.1)
            let progress = isActive ? min(max((time - start) / length, 0), 1) : 0
            let remaining = end - time
            // Last ~1.2 s: the dots gather and fade, so you can see the singing is about to start.
            let outro = isActive ? min(max(1 - remaining / 1.2, 0), 1) : 0
            let breathe = isActive && outro == 0 ? (sin(context.date.timeIntervalSinceReferenceDate * 2.4) + 1) / 2 : 0
            HStack(spacing: fontSize * 0.32 * (1 - 0.45 * outro)) {
                ForEach(0..<3) { i in
                    // Each dot fills smoothly over its third of the break.
                    let lit = min(max(progress * 3 - Double(i), 0), 1)
                    Circle()
                        .fill(.white.opacity(0.28 + 0.72 * lit))
                        .frame(width: fontSize * 0.34, height: fontSize * 0.34)
                }
            }
            .scaleEffect((1 + 0.08 * breathe) * (1 - 0.25 * outro))
            .opacity(1 - 0.7 * outro)
            .padding(.vertical, fontSize * 0.2)
            .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
        }
    }
}

// MARK: - Plain lyrics (unsynced source, or "Not Synced" mode)

/// Same type, spacing and breaks as the synced view, just everything bright and nothing moving by itself.
/// ↑ / ↓ (or the shortcuts) move the list one line at a time.
struct PlainLyricsView: View {
    @EnvironmentObject private var model: LyricsSession
    @EnvironmentObject private var settings: LyricsSettings
    let lyrics: Lyrics
    let layout: LyricsLayout
    /// The source has no timing at all (as opposed to the user turning syncing off).
    let unsyncedSource: Bool

    @State private var positions = RowPositions()
    /// The line you stepped to with ↑ / ↓ (or tapped): bright, the rest step back. Tap elsewhere to clear.
    @State private var focused: Int?

    private enum Item { case line(LyricLine), dots, space }

    private var items: [Item] {
        if lyrics.isSynced {
            return model.rows.map { row in
                if case .line(let line) = row { return .line(line) }
                return .dots
            }
        }
        var lines: [Item] = []
        var id = 0
        for entry in PlainEntry.build(lyrics) {
            switch entry {
            case .line(let text, let background, let voice):
                lines.append(.line(LyricLine(id: id, start: 0, end: 0, text: text, voice: voice, background: background)))
                id += 1
            case .spacer: lines.append(.space)
            }
        }
        return lines
    }

    var body: some View {
        let items = items
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: layout.fontSize * 0.62) {
                        // Room for the note above, which stays out of the fade.
                        if unsyncedSource { Color.clear.frame(height: 14) }
                        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                            itemView(item)
                                .opacity(focused == nil || focused == index ? 1 : 0.32)
                                .animation(.easeInOut(duration: 0.3), value: focused)
                                .onTapGesture {
                                    guard case .line = item else { focused = nil; return }
                                    focused = focused == index ? nil : index
                                }
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("plainViewport")) } action: { positions.frames[index] = $0 }
                                .id(index)
                        }
                        // Room to bring the last lines up to the top.
                        Color.clear.frame(height: geo.size.height * 0.5)
                    }
                    .padding(.horizontal, layout.horizontalPadding)
                    .padding(.top, layout.topInset + layout.fontSize * 0.5)
                    // Tapping outside the lines: back to everything bright.
                    .contentShape(Rectangle())
                    .onTapGesture { focused = nil }
                }
                .coordinateSpace(name: "plainViewport")
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 24 } action: { _, now in withAnimation(.easeOut(duration: 0.2)) { scrolledAway = now } }
                .onChange(of: settings.scale) {
                    let y = geo.size.height * 0.3
                    guard let kept = positions.frames.filter({ $0.value.minY <= y && $0.value.maxY > 0 }).max(by: { $0.value.minY < $1.value.minY }), kept.key > 0 else { return }
                    let above = max(kept.value.minY, 0), rest = max(geo.size.height - kept.value.height, 1)
                    withAnimation(LyricsSettings.motion) { proxy.scrollTo(kept.key, anchor: UnitPoint(x: 0.5, y: min(above / rest, 1))) }
                }
                .onChange(of: model.lineStep) { _, step in
                    guard let step else { return }
                    move(by: step.delta, items: items, proxy: proxy, height: geo.size.height)
                }
            }
        }
        .mask(EdgeFadeMask(topClear: max(0, layout.topInset - 26), topFade: layout.fontSize * 3.4, bottomClear: max(0, layout.bottomInset - 26), bottomFade: layout.fontSize * 4.6))
        // Above the fade, so it can be read. It steps aside once the lines scroll under it.
        .overlay(alignment: .top) {
            if unsyncedSource {
                Text("Not synced")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: settings.alignment == .center ? .center : .leading)
                    .padding(.horizontal, layout.horizontalPadding)
                    .padding(.top, layout.topInset + layout.fontSize * 0.5 - 2)
                    .opacity(scrolledAway ? 0 : 1)
                    .allowsHitTesting(false)
            }
        }
    }
    @State private var scrolledAway = false

    @ViewBuilder
    private func itemView(_ item: Item) -> some View {
        switch item {
        case .line(let line):
            LyricLineView(line: line, isActive: false, wordMode: false, fontSize: layout.fontSize,
                          alignment: lineAlignment(line, lyrics: lyrics, settings: settings), textShadow: layout.textShadow,
                          duetInset: lyrics.hasDuet ? layout.fontSize * 2.4 : 0)
        case .dots:
            StaticDots(fontSize: layout.fontSize, alignment: settings.alignment)
        case .space:
            Color.clear.frame(height: layout.fontSize * 0.3)
        }
    }

    /// ↑ / ↓: the first press picks the first line you can see, then each press moves one line.
    /// The chosen line turns bright and glides to the reading line; everything else steps back.
    private func move(by delta: Int, items: [Item], proxy: ScrollViewProxy, height: CGFloat) {
        let lineIndices = items.indices.filter { if case .line = items[$0] { return true }; return false }
        guard !lineIndices.isEmpty else { return }
        let target: Int
        if let focused, let position = lineIndices.firstIndex(of: focused) {
            target = lineIndices[min(max(position + delta, 0), lineIndices.count - 1)]
        } else {
            let top = layout.topInset + layout.fontSize * 0.5
            target = lineIndices.first { (positions.frames[$0]?.minY ?? -.infinity) >= top - 4 } ?? lineIndices[0]
        }
        let usable = max(height - layout.topInset - layout.bottomInset, 1)
        let reading = (layout.topInset + usable * 0.42) / max(height, 1)
        withAnimation(.easeInOut(duration: 0.3)) { focused = target }
        withAnimation(.spring(response: 0.6, dampingFraction: 1)) {
            proxy.scrollTo(target, anchor: UnitPoint(x: 0, y: reading))
        }
    }
}

/// The instrumental-break dots, at rest.
struct StaticDots: View {
    let fontSize: CGFloat
    let alignment: LyricsAlignment

    var body: some View {
        HStack(spacing: fontSize * 0.32) {
            ForEach(0..<3) { _ in
                Circle().fill(.white.opacity(0.45)).frame(width: fontSize * 0.34, height: fontSize * 0.34)
            }
        }
        .padding(.vertical, fontSize * 0.2)
        .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
    }
}
