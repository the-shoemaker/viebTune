import AppIntents
import SwiftUI
import WidgetKit

// The widgets as they're drawn. Also part of the app, so that scripts/dev can take pictures of them in every size.

/// A cover, or a sign for it until there is one.
struct WidgetCover: View {
    let thing: MusicThing
    var big = false
    var radius: CGFloat = 9
    var body: some View {
        let shape = thing.kind == .artist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = Board.cover(thing.thumb, big: big).flatMap(Image.init(file:)) { image.resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill() }
                else { ZStack { Rectangle().fill(.fill.secondary); Image(systemName: thing.symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(.secondary) } }
            }
            .clipShape(shape)
            .overlay { shape.stroke(.white.opacity(0.12), lineWidth: 0.5) }
            .accessibilityHidden(true)
    }
}
extension Image {
    init?(file: URL) {
        #if os(macOS)
        guard let image = NSImage(contentsOf: file) else { return nil }
        self.init(nsImage: image)
        #else
        guard let image = UIImage(contentsOfFile: file.path) else { return nil }
        self.init(uiImage: image)
        #endif
    }
}

private struct RoundButton<Press: AppIntent>: View {
    let symbol: String, label: LocalizedStringResource, press: Press
    var size: CGFloat = 32
    var isOn = false, isFilled = true
    var body: some View {
        Button(intent: press) {
            Image(systemName: symbol).font(.system(size: size * 0.44, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background { if isFilled || isOn { Circle().fill(.primary.opacity(isOn ? 0.28 : 0.14)) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(Text(label))
    }
}

private struct ExtraButton: View {
    let button: NowButton, now: NowNote
    var size: CGFloat = 32
    var body: some View {
        switch button {
        case .favorite: RoundButton(symbol: now.isFavorite ? "star.fill" : "star", label: "Favorite", press: PressIntent(.favorite), size: size, isOn: now.isFavorite)
        case .next: RoundButton(symbol: "forward.fill", label: "Next", press: PressIntent(.next), size: size)
        case .shuffle: RoundButton(symbol: "shuffle", label: "Shuffle", press: PressIntent(.shuffle), size: size, isOn: now.isShuffled)
        case .repeats: RoundButton(symbol: now.repeats == "one" ? "repeat.1" : "repeat", label: "Repeat", press: PressIntent(.repeats), size: size, isOn: now.repeats != "off")
        case .speakers: RoundButton(symbol: Self.speaker, label: "Speaker", press: OpenPlayerIntent(.speakers), size: size)
        case .none: EmptyView()
        }
    }
    #if os(macOS)
    static let speaker = "hifispeaker"
    #else
    static let speaker = "airplay.audio"
    #endif
}

private struct NowPlayButton: View {
    let now: NowNote
    var size: CGFloat = 36
    var body: some View { RoundButton(symbol: now.isPlaying ? "pause.fill" : "play.fill", label: now.isPlaying ? "Pause" : "Play", press: PressIntent(.toggle), size: size) }
}

/// Runs along by itself while the song plays.
private struct NowLine: View {
    let now: NowNote
    var times = false
    var body: some View {
        VStack(spacing: 3) {
            Group { if let span = now.span { ProgressView(timerInterval: span, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() } } else { ProgressView(value: now.share) } }
                .progressViewStyle(.linear).tint(.primary)
            if times {
                HStack {
                    if let span = now.span { Text(timerInterval: span, countsDown: false); Spacer(); Text(timerInterval: span, countsDown: true).multilineTextAlignment(.trailing) }
                    else { Text(Self.time(now.position)); Spacer(); Text(Self.time(now.duration)) }
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(Text("Time"))
    }
    private static func time(_ seconds: Double) -> String { Duration.seconds(seconds.rounded()).formatted(seconds >= 3600 ? .time(pattern: .hourMinuteSecond) : .time(pattern: .minuteSecond)) }
}

private struct Names: View {
    let thing: MusicThing
    var size: CGFloat = 14, lines = 2
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(thing.title).font(.system(size: size, weight: .semibold)).lineLimit(lines)
            if !thing.artist.isEmpty { Text(thing.artist).font(.system(size: size - 2)).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Behind everything.
struct WidgetGround: View {
    var colors: [UInt32] = []
    var cover: MusicThing?
    var isPlain = false
    var body: some View {
        if let cover, let image = Board.cover(cover.thumb, big: true).flatMap(Image.init(file:)) {
            Color.clear.overlay { image.resizable().scaledToFill() }
                .overlay { LinearGradient(stops: [.init(color: .black.opacity(0.28), location: 0), .init(color: .black.opacity(0.12), location: 0.35), .init(color: .black.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom) }.clipped()
        } else if isPlain { Rectangle().fill(.background) }
        else {
            let all = colors.count == 3 ? colors.map(Color.init(rgb:)) : [Color(rgb: 0x3C3F4A), Color(rgb: 0x31343E), Color(rgb: 0x262932)]
            LinearGradient(colors: all, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

// MARK: - The song that's playing

struct NowView: View {
    let family: WidgetFamily
    let now: NowNote?
    var look = NowLook.colors, button = NowButton.favorite, below = NowBelow.next
    var shelf: [MusicThing] = []
    /// False where the system leaves the ground away: on a tinted Home Screen, for example.
    var hasGround = true

    private var isWhite: Bool { look != .plain }

    var body: some View {
        if let now { content(now).modifier(OnColor(isOn: isWhite && hasGround && !isAccessory)) } else { nothing.modifier(OnColor(isOn: isWhite && hasGround && !isAccessory)) }
    }
    private var isAccessory: Bool {
        #if os(iOS)
        [.accessoryCircular, .accessoryInline, .accessoryRectangular].contains(family)
        #else
        false
        #endif
    }

    @ViewBuilder private func content(_ now: NowNote) -> some View {
        switch family {
        case .systemSmall: if look == .cover, hasGround { smallCover(now) } else { small(now) }
        case .systemMedium: medium(now)
        case .systemLarge: large(now)
        case .systemExtraLarge: extraLarge(now)
        #if os(iOS)
        case .accessoryCircular: circular(now)
        case .accessoryRectangular: rectangular(now)
        case .accessoryInline: Label { Text(verbatim: [now.song.title, now.song.artist].filter { !$0.isEmpty }.joined(separator: " • ")) } icon: { Image(systemName: now.isPlaying ? "music.note" : "pause.fill") }
        #endif
        default: small(now)
        }
    }

    private func small(_ now: NowNote) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                WidgetCover(thing: now.song, big: true).frame(width: 66, height: 66)
                Spacer(minLength: 6)
                VStack(spacing: 4) { NowPlayButton(now: now, size: button == .none ? 40 : 34); ExtraButton(button: button, now: now, size: 28) }
            }
            Spacer(minLength: 6)
            Names(thing: now.song)
        }
    }
    private func smallCover(_ now: NowNote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) { Spacer(); ExtraButton(button: button, now: now, size: 34); NowPlayButton(now: now, size: 34) }
            Spacer(minLength: 0)
            Names(thing: now.song)
        }
    }

    private func buttons(_ now: NowNote, _ size: CGFloat = 34) -> some View {
        HStack(spacing: 0) {
            RoundButton(symbol: "backward.fill", label: "Previous", press: PressIntent(.previous), size: size, isFilled: false)
            Spacer(minLength: 2)
            NowPlayButton(now: now, size: size * 1.12)
            Spacer(minLength: 2)
            RoundButton(symbol: "forward.fill", label: "Next", press: PressIntent(.next), size: size, isFilled: false)
            // Next is there anyway.
            if button != .none, button != .next { Spacer(minLength: 2); ExtraButton(button: button, now: now, size: size) }
        }
    }
    private func medium(_ now: NowNote) -> some View {
        HStack(spacing: 14) {
            if look != .cover || !hasGround { WidgetCover(thing: now.song, big: true, radius: 11) }
            controls(now)
        }
    }
    /// A long title gets a second line where there's room for one.
    private func controls(_ now: NowNote) -> some View {
        ViewThatFits(in: .vertical) { controls(now, lines: 2, times: true); controls(now, lines: 1, times: true); controls(now, lines: 1, times: false) }
    }
    private func controls(_ now: NowNote, lines: Int, times: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Names(thing: now.song, size: 15, lines: lines).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            NowLine(now: now, times: times)
            Spacer(minLength: 0)
            buttons(now, lines == 2 ? 31 : 34)
        }
    }
    private func large(_ now: NowNote) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                WidgetCover(thing: now.song, big: true, radius: 11).frame(width: 118, height: 118)
                controls(now)
            }
            .frame(height: 118)
            lower(now, rows: 4, across: 4)
        }
    }
    private func extraLarge(_ now: NowNote) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                HStack { Spacer(minLength: 0); WidgetCover(thing: now.song, big: true, radius: 12); Spacer(minLength: 0) }
                Names(thing: now.song, size: 16, lines: 1)
                NowLine(now: now, times: true)
                buttons(now)
            }
            .frame(maxWidth: .infinity)
            lower(now, rows: 6, across: 3).frame(maxWidth: .infinity)
        }
    }

    /// The next songs, or a shelf.
    @ViewBuilder private func lower(_ now: NowNote, rows: Int, across: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(NowBelow.caseDisplayRepresentations[below]!.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            if below == .next {
                if now.next.isEmpty { Empty(text: "Nothing comes after this song.") }
                else {
                    ForEach(Array(now.next.prefix(rows).enumerated()), id: \.offset) { i, song in
                        Button(intent: JumpIntent(song, place: i)) {
                            HStack(spacing: 10) { WidgetCover(thing: song, radius: 6).frame(width: 36, height: 36); Names(thing: song, size: 13, lines: 1) }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).frame(maxHeight: .infinity)
                    }
                    // Few songs stay at the top.
                    ForEach(0..<max(rows - now.next.count, 0), id: \.self) { _ in Color.clear.frame(maxHeight: .infinity) }
                }
            } else if shelf.isEmpty { Empty(text: "Nothing here yet.") }
            else { ShelfGrid(things: shelf, columns: across, rows: 2, names: false, press: .play) }
        }
    }

    private struct Empty: View {
        let text: LocalizedStringResource
        var body: some View { Text(text).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity) }
    }

    #if os(iOS)
    private func circular(_ now: NowNote) -> some View {
        Button(intent: PressIntent(.toggle)) {
            ZStack {
                Group { if let span = now.span { ProgressView(timerInterval: span, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() } } else { ProgressView(value: now.share) } }.progressViewStyle(.circular)
                Image(systemName: now.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 20, weight: .semibold))
            }
        }
        .buttonStyle(.plain).accessibilityLabel(Text(now.isPlaying ? "Pause" : "Play"))
    }
    private func rectangular(_ now: NowNote) -> some View {
        // The title gets the whole width: next to two buttons hardly a word of it would be left.
        VStack(alignment: .leading, spacing: 3) {
            Text(now.song.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).widgetAccentable()
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 5) {
                    if !now.song.artist.isEmpty { Text(now.song.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                    NowLine(now: now)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                NowPlayButton(now: now, size: 32)
                if button != .none { ExtraButton(button: button, now: now, size: 32) }
            }
        }
        .frame(maxHeight: .infinity)
    }
    #endif

    @ViewBuilder private var nothing: some View {
        #if os(iOS)
        switch family {
        case .accessoryCircular: Button(intent: PressIntent(.library)) { ZStack { AccessoryWidgetBackground(); Image(systemName: "shuffle").font(.system(size: 20, weight: .semibold)) } }.buttonStyle(.plain).accessibilityLabel(Text("Shuffle Library"))
        case .accessoryInline: Label("Not Playing", systemImage: "music.note")
        case .accessoryRectangular: HStack { Text("Not Playing").font(.system(size: 14, weight: .semibold)); Spacer(); RoundButton(symbol: "shuffle", label: "Shuffle Library", press: PressIntent(.library), size: 32) }.frame(maxHeight: .infinity)
        default: calm
        }
        #else
        calm
        #endif
    }
    private var calm: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note").font(.system(size: 26, weight: .medium)).foregroundStyle(.secondary)
            Text("Not Playing").font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Button(intent: PressIntent(.library)) { Label("Shuffle Library", systemImage: "shuffle").font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 11).padding(.vertical, 7).background(Capsule().fill(.primary.opacity(0.14))) }.buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// White text, in light mode as well.
private struct OnColor: ViewModifier { let isOn: Bool; func body(content: Content) -> some View { if isOn { content.environment(\.colorScheme, .dark).foregroundStyle(.white) } else { content } } }

// MARK: - A shelf of covers

/// Covers that fill the room they get, always whole ones.
struct ShelfGrid: View {
    let things: [MusicThing]
    let columns: Int, rows: Int
    let names: Bool, press: PressChoice
    var gap: CGFloat = 10
    private static let text: CGFloat = 29

    var body: some View {
        GeometryReader { room in
            let extra = names ? Self.text : 0
            let plan = plan(room.size, extra)
            // Full ones reach from edge to edge. Fewer covers get bigger instead.
            let isFull = things.count >= columns * rows
            let across = plan.columns > 1 ? min((room.size.width - plan.side * CGFloat(plan.columns)) / CGFloat(plan.columns - 1), isFull ? .infinity : gap * 1.6) : 0
            let down = plan.rows > 1 ? min((room.size.height - (plan.side + extra) * CGFloat(plan.rows)) / CGFloat(plan.rows - 1), gap * 2.4) : 0
            VStack(alignment: .leading, spacing: down) {
                ForEach(0..<plan.rows, id: \.self) { row in
                    HStack(alignment: .top, spacing: across) {
                        ForEach(0..<plan.columns, id: \.self) { column in
                            let i = row * plan.columns + column
                            if things.indices.contains(i) { cell(things[i], plan.side) } else { Color.clear.frame(width: plan.side, height: plan.side + extra) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: names ? .leading : .center)
        }
    }

    /// The layout that makes the covers biggest while showing as many as there's meant to be room for.
    private func plan(_ room: CGSize, _ extra: CGFloat) -> (columns: Int, rows: Int, side: CGFloat) {
        let count = min(things.count, columns * rows)
        func side(_ columns: Int, _ rows: Int) -> CGFloat {
            max(min((room.width - gap * CGFloat(columns - 1)) / CGFloat(columns), (room.height - gap * CGFloat(rows - 1)) / CGFloat(rows) - extra), 10)
        }
        guard count < columns * rows else { return (columns, rows, side(columns, rows)) }
        return (1...rows).map { r in let c = max((count + r - 1) / r, 1); return (c, r, side(c, r)) }.filter { $0.0 <= columns }.max { $0.2 < $1.2 } ?? (columns, rows, side(columns, rows))
    }

    private func cell(_ thing: MusicThing, _ side: CGFloat) -> some View {
        PressThing(thing: thing, press: press) {
            VStack(alignment: thing.kind == .artist ? .center : .leading, spacing: 4) {
                WidgetCover(thing: thing, radius: min(side * 0.13, 12)).frame(width: side, height: side)
                if names {
                    VStack(alignment: thing.kind == .artist ? .center : .leading, spacing: 0) {
                        Text(thing.title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                        Text(thing.artist.isEmpty ? String(localized: thing.kindName) : thing.artist).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(width: side, height: Self.text - 4, alignment: thing.kind == .artist ? .top : .topLeading)
                }
            }
            .contentShape(Rectangle())
        }
    }
}

struct PressThing<Label: View>: View {
    let thing: MusicThing, press: PressChoice
    @ViewBuilder let label: Label
    var body: some View {
        Group { if press == .open { Button(intent: OpenThingIntent(thing)) { label } } else { Button(intent: PlayThingIntent(thing, shuffled: press == .shuffle)) { label } } }
            .buttonStyle(.plain).accessibilityLabel(Text(verbatim: thing.title))
    }
}

struct ShelfView: View {
    let family: WidgetFamily
    let shelf: ShelfChoice, things: [MusicThing]
    var press = PressChoice.play, names = true

    private var size: (Int, Int) {
        switch family {
        case .systemSmall: things.count == 1 ? (1, 1) : (2, 2)
        case .systemMedium: names ? (4, 1) : (5, 2)
        case .systemLarge: names ? (3, 2) : (4, 4)
        case .systemExtraLarge: names ? (6, 2) : (8, 4)
        default: (2, 2)
        }
    }
    /// The heading takes room that the covers of a small one need more.
    private var hasTitle: Bool { family != .systemSmall && names }

    var body: some View {
        if things.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: shelf == .pinned ? "pin" : "square.stack").font(.system(size: 24, weight: .medium)).foregroundStyle(.secondary)
                Text(shelf == .mine ? "Choose your music by editing the widget." : shelf == .pinned ? "Pin something in viebTune and it shows up here." : "Nothing here yet.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if hasTitle { Text(shelf == .mine ? "Your Music" : shelf.title).font(.system(size: 13, weight: .semibold)).lineLimit(1) }
                ShelfGrid(things: things, columns: size.0, rows: size.1, names: names && family != .systemSmall, press: press, gap: family == .systemSmall ? 8 : 10)
            }
        }
    }
}

// MARK: - One thing

struct ThingView: View {
    let family: WidgetFamily
    let thing: MusicThing?
    var shuffled = false, hasGround = true

    var body: some View {
        if let thing {
            switch family {
            #if os(iOS)
            case .accessoryCircular:
                PressThing(thing: thing, press: shuffled ? .shuffle : .play) { ZStack { AccessoryWidgetBackground(); VStack(spacing: 1) { Image(systemName: thing.symbol).font(.system(size: 15, weight: .medium)); Image(systemName: shuffled ? "shuffle" : "play.fill").font(.system(size: 13, weight: .bold)) } } }
            case .accessoryRectangular:
                PressThing(thing: thing, press: shuffled ? .shuffle : .play) {
                    HStack(spacing: 8) {
                        Image(systemName: shuffled ? "shuffle" : "play.fill").font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34).background(Circle().fill(.primary.opacity(0.18)))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(thing.title).font(.system(size: 14, weight: .semibold)).lineLimit(2).widgetAccentable()
                            Text(thing.artist.isEmpty ? String(localized: thing.kindName) : thing.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: .infinity)
                }
            #endif
            default:
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        if !hasGround || Board.cover(thing.thumb) == nil { WidgetCover(thing: thing, big: true).frame(width: 66, height: 66) }
                        Spacer(minLength: 0)
                        RoundButton(symbol: shuffled ? "shuffle" : "play.fill", label: "Play", press: PlayThingIntent(thing, shuffled: shuffled), size: 38)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(thing.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                        Text(thing.artist.isEmpty ? String(localized: thing.kindName) : thing.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .modifier(OnColor(isOn: hasGround))
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "hand.tap").font(.system(size: 22, weight: .medium)).foregroundStyle(.secondary)
                if !isRound { Text("Choose your music by editing the widget.").font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).minimumScaleFactor(0.7) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    /// No room for a sentence.
    private var isRound: Bool {
        #if os(iOS)
        family == .accessoryCircular
        #else
        false
        #endif
    }
}
