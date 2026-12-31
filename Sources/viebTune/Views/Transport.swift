import SwiftUI

struct TransportButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 15
    var active = false
    /// For switches: grey when off.
    var quiet = false
    /// Bigger and bolder, in the accent colour when on. For buttons that open something.
    var raised = false
    /// Title and text shown while you hold the button.
    var explained: (title: String, text: String)?
    /// Something more to choose while you hold it.
    var choice: (title: String, text: String, symbol: String, action: () -> Void)?
    /// As it was when the bubble opened. It mustn't change while it closes.
    @State private var offered: (title: String, text: String, symbol: String, action: () -> Void)?
    /// The symbol dims and brightens with the sound.
    var fade: Player.Fade?
    /// For the volume, from 0 to 1: a speaker that shows it, in place of the symbol.
    var speaker: Double?
    let action: () -> Void
    @State private var hovering = false
    @State private var explaining = false
    /// Letting go after holding isn't a tap.
    @State private var held = false
    /// Where the bubble is, to choose it by letting go over it.
    @State private var reach = Reach()

    var body: some View {
        Button { if held { held = false } else { Haptics.tap(); action() } } label: {
            Group { if let speaker { SpeakerSign(level: speaker, size: size) } else { Image(systemName: symbol).contentTransition(.symbolEffect(.replace)) } }
                .font(.system(size: raised ? size + 3 : size, weight: raised ? .semibold : .medium))
                .foregroundStyle(active ? AnyShapeStyle(.tint) : quiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                // With a neutral accent colour, this shows what's open.
                .overlay(alignment: .bottom) { if raised { Circle().fill(.tint).frame(width: 4, height: 4).scaleEffect(active ? 1 : 0).animation(.spring(response: 0.3, dampingFraction: 0.7), value: active).geometryGroup().offset(y: 7) } }
                .frame(width: size + (raised ? 20 : quiet ? 22 : 15), height: size + (raised ? 20 : quiet ? 22 : 15))
                .background { Circle().fill(.primary.opacity(hovering ? 0.1 : active && quiet ? 0.08 : 0)).padding(raised ? 0 : quiet ? -size * 0.12 : 1 - size * 0.32).animation(.easeOut(duration: 0.15), value: hovering) }
                // The arrows are wide: the circle reaches past the button, so there's room around them in every size.
                // Moves as one piece with the bar it sits in, whatever it animates itself.
                .geometryGroup()
                .contentShape(Circle())
                .modifier(FadesAlong(fade: fade))
        }
        .buttonStyle(.plain)
        // Held a moment, the bubble opens: the system's own long press, which starts counting with the touch.
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.35).onEnded { _ in held = true; Haptics.lift(); offered = choice; reach.over = false; explaining = true }, isEnabled: explained != nil || choice != nil)
        // Without letting go you can slide onto it, and letting go there chooses it.
        .simultaneousGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                guard explaining, offered != nil else { return }
                let over = reach.contains(value.location)
                if over != reach.over { reach.over = over; if over { Haptics.tick() } }
            }
            .onEnded { value in
                guard explaining, let chosen = offered, reach.contains(value.location) else { return }
                explaining = false; Haptics.drop(); chosen.action()
            }, isEnabled: choice != nil)
        .popover(isPresented: $explaining, arrowEdge: .top) {
            if let choice = offered {
                Button { explaining = false; Haptics.drop(); choice.action() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: choice.symbol).font(.system(size: 17, weight: .medium)).frame(width: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(choice.title).font(.system(size: 15, weight: .semibold))
                            Text(choice.text).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle())
                    .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.primary.opacity(reach.over ? 0.12 : 0)).padding(4).animation(.easeOut(duration: 0.12), value: reach.over) }
                }
                .buttonStyle(.plain).fixedSize().presentationCompactAdaptation(.popover)
                .background { Reach.Place(reach: reach) }
            } else if let explained {
                VStack(alignment: .leading, spacing: 4) {
                    Text(explained.title).font(.system(size: 14, weight: .semibold))
                    Text(explained.text).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 230, alignment: .leading).padding(16).presentationCompactAdaptation(.popover)
            }
        }
        .onChange(of: explaining) { if !explaining { held = false; reach.over = false } }
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityActions { if let choice { Button(choice.title, action: choice.action) } }
    }
}

/// Play and pause, with a slow way in and out when you hold it.
struct PlayButton: View {
    let size: CGFloat
    private var player: Player { .shared }

    var body: some View {
        let on = player.isPlaying, out = on && player.fading != .falling
        TransportButton(symbol: on ? "pause.fill" : "play.fill", label: on ? say("Pause") : say("Play"), size: size,
                        choice: (out ? say("Fade Out") : say("Fade In"), out ? say("Pauses after \(Int(Player.fadeLength)) seconds") : say("Over \(Int(Player.fadeLength)) seconds"),
                                 out ? "speaker.wave.1" : "speaker.wave.2", { out ? player.fadeOut() : player.fadeIn() }),
                        fade: player.fading) { player.toggle() }
    }
}

/// Previous and next. Holding them goes over smoothly instead.
struct MixButton: View {
    let forward: Bool
    let size: CGFloat
    private var player: Player { .shared }

    var body: some View {
        let entry = player.canMix ? (forward ? player.mixesForward : player.mixesBack) : nil
        TransportButton(symbol: forward ? "forward.fill" : "backward.fill", label: forward ? say("Next") : say("Previous"), size: size,
                        choice: entry.map { entry in (forward ? say("Mix into Next Song") : say("Mix into Previous Song"), entry.track.title, "dial.medium", { player.mix(into: entry) }) }) { forward ? player.next() : player.previous() }
    }
}

/// In a song's menu while another one plays.
struct MixItem: View {
    let song: Item
    var entry: Player.Entry?
    var body: some View {
        let player = Player.shared
        if player.canMix, player.track?.ratingKey != song.ratingKey, player.isAvailable(song) {
            Button("Mix In Now", systemImage: "dial.medium") { if let entry { player.mix(into: entry) } else { player.mix(into: song) } }
        }
    }
}

private struct FadesAlong: ViewModifier {
    let fade: Player.Fade?
    @State private var strength = 1.0
    private static func shown(_ progress: Double) -> Double { 0.35 + 0.65 * progress }

    func body(content: Content) -> some View {
        content.opacity(strength)
            // Put on the screen in the middle of a fade.
            .onAppear { if fade != nil { strength = Self.shown(Player.shared.fadeProgress); follow() } }
            .onChange(of: fade) { follow() }
    }

    private func follow() {
        guard let fade else { return withAnimation(.smooth(duration: 0.5)) { strength = 1 } }
        let progress = Player.shared.fadeProgress, goal = fade == .rising ? 1.0 : 0, time = abs(goal - progress) * Player.fadeLength
        // Out of silence: the symbol sinks gently while it changes, then comes up with the sound.
        guard fade == .rising, strength > Self.shown(progress) + 0.1 else { return withAnimation(.linear(duration: time)) { strength = Self.shown(goal) } }
        withAnimation(.smooth(duration: 0.7)) { strength = Self.shown(0.05) } completion: {
            guard Player.shared.fading == .rising else { return }
            withAnimation(.linear(duration: max(time - 0.7, 0.1))) { strength = 1 }
        }
    }
}

/// In a song's menu while nothing plays.
struct FadeInItem: View {
    let play: () -> Void
    var body: some View { if !Player.shared.isPlaying { Button("Play with Fade-In", systemImage: "speaker.wave.2") { Player.shared.fadeIn(play) } } }
}

struct Transport: View {
    var scale: CGFloat = 1
    var spacing: CGFloat = 8
    /// From 0 to 1: how much room there is for buttons that jump within the song.
    var roomForSkips: CGFloat = 1
    /// The same for shuffle and repeat.
    var roomForEnds: CGFloat = 1
    private var back: Int { roomForSkips > 0 ? Extras.shared.skipBack : 0 }
    private var ahead: Int { roomForSkips > 0 ? Extras.shared.skipAhead : 0 }
    private var player: Player { .shared }

    private var repeating: (title: String, text: String) {
        switch player.repeatMode {
        case .off: (say("Repeat Is Off"), player.autoplay ? say("When the queue runs out, autoplay goes on with music that fits.") : say("The music stops after the last song."))
        case .all: (say("Repeat All"), say("After the last song, the queue starts again from the top."))
        case .one: (say("Repeat One"), say("This song plays again and again until you skip it or tap once more."))
        }
    }

    var body: some View {
        // Two more buttons: big rows get a little smaller so that everything stays on the same line.
        let skips = back + ahead > 0, scale = skips && scale > 1 ? max(1, scale * 0.82) : scale
        // The space between them belongs to the buttons, so it goes when they do.
        let between = skips ? spacing + (max(2, spacing * 0.38) - spacing) * roomForSkips : spacing
        HStack(spacing: 0) {
            Group {
            TransportButton(symbol: "shuffle", label: player.shuffle ? say("Shuffle is on") : say("Shuffle"), size: 12.5 * scale, active: player.shuffle, quiet: true,
                            explained: player.shuffle ? (say("Shuffle Is On"), say("Upcoming songs play in random order. Songs you queued yourself come first.")) : (say("Shuffle Is Off"), say("Songs play in their own order."))) { player.toggleShuffle() }.padding(.horizontal, between / 2).modifier(Yields(room: roomForEnds))
            MixButton(forward: false, size: 15 * scale).padding(.horizontal, between / 2)
            Group { if back > 0 { skip(-back, scale) } else if skips { gap(scale) } }.padding(.horizontal, between / 2).modifier(Yields(room: roomForSkips))
            ZStack {
                // A fade-in starts silently anyway, so the symbol stays.
                if player.isWaiting, player.fading == nil {
                    ProgressView().controlSize(.small).frame(width: 37 * scale, height: 37 * scale).help("Waiting for your server")
                } else {
                    PlayButton(size: 22 * scale)
                }
            }
            .frame(width: 37 * scale, height: 37 * scale).padding(.horizontal, between / 2)
            Group { if ahead > 0 { skip(ahead, scale) } else if skips { gap(scale) } }.padding(.horizontal, between / 2).modifier(Yields(room: roomForSkips))
            MixButton(forward: true, size: 15 * scale).padding(.horizontal, between / 2)
            TransportButton(symbol: player.repeatMode == .one ? "repeat.1" : "repeat", label: player.repeatMode == .off ? say("Repeat") : player.repeatMode == .all ? say("Repeating everything") : say("Repeating this song"), size: 12.5 * scale, active: player.repeatMode != .off, quiet: true, explained: repeating) { player.cycleRepeat() }.padding(.horizontal, between / 2).modifier(Yields(room: roomForEnds))
            }
        }
        .padding(.horizontal, -between / 2)
        .disabled(player.track == nil)
        .opacity(player.track == nil ? 0.4 : 1)
    }

    /// Keeps play in the middle when only one side has a button.
    private func gap(_ scale: CGFloat) -> some View { Color.clear.frame(width: 15.5 * scale + 15, height: 1) }

    private func skip(_ seconds: Int, _ scale: CGFloat) -> some View {
        TransportButton(symbol: "go\(seconds < 0 ? "back" : "for")ward.\(abs(seconds))", label: seconds < 0 ? say("\(abs(seconds)) Seconds Back") : say("\(abs(seconds)) Seconds Ahead"), size: 15.5 * scale) { player.skip(by: Double(seconds)) }
            .transition(.scale(scale: 0.6).combined(with: .opacity))
    }
}

/// Gives up its width smoothly where there's no room for it.
struct Yields: ViewModifier {
    let room: CGFloat
    func body(content: Content) -> some View {
        Narrowed(share: room) { content }
            .opacity(room).allowsHitTesting(room > 0.6).accessibilityHidden(room == 0)
    }
    private struct Narrowed: Layout {
        let share: CGFloat
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
            return CGSize(width: (sizes.map(\.width).max() ?? 0) * share, height: sizes.map(\.height).max() ?? 0)
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for one in subviews { one.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified) }
        }
    }
}

/// A speaker for a volume from 0 to 1, as in GlassFin. The speaker itself never moves or changes: each wave draws itself out from
/// its middle and goes back into it, and muted, a slash is drawn across. Only plain shapes: on glass, a gap cut out with a blend
/// mode is painted white instead.
struct SpeakerSign: View {
    /// For where only a symbol's name will do.
    static let symbol = "speaker.wave.2.fill"
    let level: Double
    var size: CGFloat = 13
    var weight = Font.Weight.medium

    var body: some View {
        let silent = level <= 0, low = level < 0.4
        let line = StrokeStyle(lineWidth: size * 0.09, lineCap: .round)
        ZStack(alignment: .leading) {
            Image(systemName: "speaker.fill").font(.system(size: size, weight: weight))
                .mask { Slash(drawn: silent ? 1 : 0, em: size, gap: 0.21).fill(style: FillStyle(eoFill: true)) }
            Wave(middle: 1.013, half: 0.177, depth: 0.053, drawn: silent ? 0 : 1, em: size).stroke(style: line).opacity(silent ? 0 : 1)
            Wave(middle: 1.236, half: 0.307, depth: 0.092, drawn: low ? 0 : 1, em: size).stroke(style: line).opacity(low ? 0 : 1)
            Slash(drawn: silent ? 1 : 0, em: size).stroke(style: line).opacity(silent ? 1 : 0)
        }
        // As big as the system's speaker with two waves, whatever shows.
        .frame(width: size * 1.39, height: size * 1.03, alignment: .leading)
        .animation(.smooth(duration: 0.24), value: silent)
        .animation(.smooth(duration: 0.24), value: low)
    }

    // All measures are parts of the font size (em), taken from the system's symbols.

    /// An arc like a ")": its middle so far from the left, reaching half that far up and down, its ends so far back.
    private struct Wave: Shape {
        let middle: CGFloat, half: CGFloat, depth: CGFloat
        var drawn: CGFloat
        let em: CGFloat
        var animatableData: CGFloat { get { drawn } set { drawn = newValue } }

        func path(in rect: CGRect) -> Path {
            let radius = (half * half + depth * depth) / (2 * depth), reach = asin(half / radius) * min(max(drawn, 0), 1)
            return Path { $0.addArc(center: CGPoint(x: rect.minX + (middle - radius) * em, y: rect.midY), radius: radius * em, startAngle: .radians(-reach), endAngle: .radians(reach), clockwise: false) }
        }
    }

    /// From the speaker's top left across it, as far as it's drawn. With a gap: everything but a strip that wide along it.
    private struct Slash: Shape {
        var drawn: CGFloat
        let em: CGFloat
        var gap: CGFloat?
        var animatableData: CGFloat { get { drawn } set { drawn = newValue } }

        func path(in rect: CGRect) -> Path {
            let from = CGPoint(x: rect.minX + 0.075 * em, y: rect.midY - 0.4 * em), way = 0.84 * em * min(max(drawn, 0), 1)
            let line = Path { $0.move(to: from); $0.addLine(to: CGPoint(x: from.x + way, y: from.y + way)) }
            guard let gap else { return line }
            var rest = Path(rect.insetBy(dx: -em, dy: -em))
            if drawn > 0.001 { rest.addPath(line.strokedPath(StrokeStyle(lineWidth: gap * em, lineCap: .round))) }
            return rest
        }
    }
}

struct Volume: View {
    /// From 0 to 1: how much room there is for the slider.
    var room: CGFloat = 1
    var tint: Color = .primary
    var width: CGFloat = 84
    private var player: Player { .shared }

    var body: some View {
        let goal = player.muted ? 0 : player.volume
        HStack(spacing: 0) {
            TransportButton(symbol: SpeakerSign.symbol, label: player.muted ? say("Unmute") : say("Mute"), size: 13, speaker: goal) { player.toggleMute() }
            if room > 0 {
                SlimSlider(value: goal, range: 0...1, tint: tint, label: say("Volume"), live: true) { player.setVolume($0) }
                    .frame(width: width * room)
                    // Clear of the speaker's circle, which reaches past the button when the pointer is on it.
                    .padding(.leading, 10 * room).opacity(room)
            }
        }
    }
}

/// Only the speaker: a click opens the slider. Saves the room a slider takes all the time.
struct VolumeButton: View {
    @State private var open = false
    private var player: Player { .shared }

    var body: some View {
        let goal = player.muted ? 0 : player.volume
        TransportButton(symbol: SpeakerSign.symbol, label: say("Volume"), size: 13, active: open, speaker: goal) { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .top) {
                VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Button { player.toggleMute() } label: {
                        SpeakerSign(level: goal).frame(width: 22, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(player.muted ? "Unmute" : "Mute")
                    // The popover hands the keyboard to its first control, and the Mac paints a grey disc behind it.
                    .focusEffectDisabled()
                    SlimSlider(value: goal, range: 0...1, label: say("Volume"), live: true) { player.setVolume($0) }.frame(width: 170)
                    Text("\(Int((goal * 100).rounded()))").font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.secondary).frame(width: 26, alignment: .trailing)
                }
                .padding(.horizontal, 7)
                #if os(macOS)
                // Where the sound goes belongs to how loud it is, and takes no room in the player.
                Divider().padding(.horizontal, 8)
                SpeakerList { open = false }
                #endif
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 8)
            }
            // For pictures of it: clicks made up by the dev tools don't reach the player bar's popover.
            .task {
                guard AppInfo.isDemo, AppInfo.env["VIEBTUNE_SHOW"]?.contains("volopen") == true else { return }
                try? await Task.sleep(for: .seconds(2.5)); open = true
            }
    }
}

/// The bubble of a held button: where it is, and whether the finger or pointer is over it.
@MainActor @Observable final class Reach {
    var over = false
    @ObservationIgnored var frame = CGRect.null

    /// The bubble is a window of its own on the Mac, so the pointer is asked where it is on the screen.
    func contains(_ point: CGPoint) -> Bool {
        #if os(macOS)
        return frame.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation)
        #else
        return frame.insetBy(dx: -10, dy: -10).contains(point)
        #endif
    }

    struct Place: View {
        let reach: Reach
        var body: some View {
            #if os(macOS)
            Probe(reach: reach)
            #else
            Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { reach.frame = $0 }
            #endif
        }
    }
    #if os(macOS)
    private struct Probe: NSViewRepresentable {
        let reach: Reach
        final class View: NSView {
            weak var reach: Reach?
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            override func layout() { super.layout(); tell() }
            override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); DispatchQueue.main.async { [weak self] in self?.tell() } }
            func tell() { if let window { reach?.frame = window.convertToScreen(convert(bounds, to: nil)) } }
        }
        func makeNSView(context: Context) -> View { let view = View(); view.reach = reach; return view }
        func updateNSView(_ view: View, context: Context) { view.reach = reach; view.tell() }
    }
    #endif
}
