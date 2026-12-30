import SwiftUI

/// On iPhone the same as everything above it in the player, so the buttons line up.
#if os(macOS)
private let margin: CGFloat = 22, listEnd: CGFloat = 40
/// How far the list goes on under the buttons above and the player below, fading out on the way.
private let above: CGFloat = 26, below: CGFloat = 0, bar: CGFloat = 30
#else
private let margin: CGFloat = 24, listEnd: CGFloat = 118
private let above: CGFloat = 64, below: CGFloat = 40
#endif

/// The current song, your own picks, the rest of the album or playlist, and autoplay. Plus what you've heard.
struct QueueView: View {
    /// On the Mac: the play bar lies over the lower end. Otherwise the window ends there, and the list goes right up to that.
    var underBar = false
    private var player: Player { .shared }
    private var nav: Navigator { .shared }
    /// The list you don't see is there too, a moment later. Made only when you switch, it would hold up the switch itself.
    @State private var hasBoth = false

    @ViewBuilder private func list(_ isHistory: Bool) -> some View {
        let shown = nav.queueHistory == isHistory
        if shown || hasBoth {
            Group { if isHistory { HistoryList() } else { QueueList() } }
                .opacity(shown ? 1 : 0).allowsHitTesting(shown).accessibilityHidden(!shown).transition(.opacity)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            ZStack { list(false); list(true) }
                .task { try? await Task.sleep(for: .seconds(0.8)); if !Task.isCancelled { hasBoth = true } }
                .contentMargins(.top, above, for: .scrollContent)
                // Songs dissolve slowly behind the buttons above and the player below.
                #if os(iOS)
                // Gone under most of the switch, so its glass has little behind it; the fade starts under its lower edge and is done right below.
                .mask(EdgeFadeMask(topClear: 36, topFade: 28, bottomClear: 0, bottomFade: 176))
                .padding(.bottom, -below)
                #else
                .contentMargins(.bottom, underBar ? bar : 0, for: .scrollContent)
                .mask(EdgeFadeMask(topClear: 0, topFade: 84, bottomClear: 0, bottomFade: underBar ? 64 + bar : 0))
                .padding(.top, -above).padding(.bottom, underBar ? -bar : 0)
                #endif
            // On the Mac these are in the title bar, above the list.
            #if os(iOS)
            HStack(spacing: 10) { QueueTabs(); QueueButtons().offset(x: 7) }.buttonStyle(BareButton()).padding(.horizontal, margin).padding(.vertical, 8)
            #endif
        }
        .animation(.smooth(duration: 0.25), value: nav.queueHistory)
    }
}

struct QueueTabs: View {
    @Bindable private var nav = Navigator.shared
    var body: some View {
        #if os(macOS)
        Picker("Show", selection: $nav.queueHistory) { Text("Queue").tag(false); Text("History").tag(true) }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        #else
        // Exactly as high as the round button beside it.
        SwitchTabs(options: [(false, say("Queue")), (true, say("History"))], selection: nav.queueHistory, height: 34) { nav.queueHistory = $0 }
        #endif
    }
}

struct QueueButtons: View {
    @AppStorage("transition") private var transition = Transition.off
    private var player: Player { .shared }

    var body: some View {
        if player.undoable != nil {
            Button("Undo", systemImage: "arrow.uturn.backward") { Haptics.drop(); withAnimation(.smooth(duration: 0.28)) { player.undo() } }
                .labelStyle(.iconOnly).help("Undo the last change to the queue")
        }
        Menu("Queue Options", systemImage: "ellipsis") {
            Toggle("Autoplay", systemImage: "infinity", isOn: Binding(get: { player.autoplay }, set: { on in withAnimation(.smooth(duration: 0.28)) { player.autoplay = on } }))
            Picker("Between Songs", systemImage: transition.symbol, selection: $transition) {
                ForEach(Transition.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.menu)
            Divider()
            let coming = ([player.current].compactMap { $0 } + player.upcoming).map(\.track), whole = player.wholeQueue
            if whole.count > coming.count {
                Menu("Save as Playlist", systemImage: "text.badge.plus") {
                    Button { Navigator.shared.prompt = .newPlaylist(whole) } label: { Text("The Whole Queue…"); Text("\(songs(whole.count)), also what already played") }
                    Button { Navigator.shared.prompt = .newPlaylist(coming) } label: { Text("From This Song On…"); Text(songs(coming.count)) }
                }
            } else {
                Button("Save as Playlist…", systemImage: "text.badge.plus") { Navigator.shared.prompt = .newPlaylist(coming) }.disabled(coming.isEmpty)
            }
            Divider()
            Button(role: .destructive) { player.clear(.user) } label: { TrashLabel("Clear Up Next") }.disabled(player.upcoming(.user).isEmpty)
            Button(role: .destructive) { player.remove(Set(player.upcoming.map(\.id))) } label: { TrashLabel("Clear Everything After This Song") }
                .disabled(player.upcoming.isEmpty)
        }
        .labelStyle(.iconOnly).menuIndicator(.hidden).help("More for the queue")
    }
}

private struct HistoryList: View {
    private var player: Player { .shared }

    @ViewBuilder private func menu(_ entry: Player.Entry) -> some View {
        Button("Play Again", systemImage: "play") { player.replay(entry) }
        FadeInItem { player.replay(entry) }
        MixItem(song: entry.track)
        ItemMenu(item: entry.track)
    }

    var body: some View {
        if player.history.isEmpty {
            ContentUnavailableView("Nothing Yet", systemImage: "clock", description: Text("Songs you’ve heard show up here."))
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(player.history.reversed()) { entry in
                        #if os(macOS)
                        let row = QueueRow(entry: entry, play: { player.replay(entry) }, menu: AnyView(menu(entry)), click: { if $0 == 2 { player.replay(entry) } })
                        #else
                        let row = QueueRow(entry: entry, play: { player.replay(entry) }, menu: AnyView(menu(entry)))
                        #endif
                        row.frame(height: QueueList.rowHeight)
                            .itemMenu { menu(entry) }
                            #if os(iOS)
                            .onTapGesture { player.replay(entry) }
                            #endif
                            .modifier(RowSwipes(item: entry.track, margin: margin))
                    }
                }
                .padding(.top, margin > 16 ? 16 : 0).padding(.bottom, listEnd)
            }
            .swipeableRows()
        }
    }
}

// MARK: - Queue

/// Places every row itself, so a dragged song can follow the pointer exactly while the others make room.
/// Only rows near the visible part exist.
private struct QueueList: View {
    #if os(macOS)
    static let rowHeight: CGFloat = 52
    #else
    static var rowHeight: CGFloat { 60 * TextScale.now }
    #endif

    private enum Slot: Identifiable {
        case title(String, String, detail: String?, Player.Source?)
        case hint(String, Player.Source?)
        case row(Player.Entry, Player.Source?)

        var id: String {
            switch self {
            case .title(let id, _, _, _): "title-" + id
            case .hint(let text, _): "hint-" + text
            case .row(let entry, _): entry.id.uuidString
            }
        }
        var height: CGFloat {
            switch self {
            case .title(_, _, let detail, _): (detail == nil ? 40 : 50) * TextScale.now
            case .hint: 44 * TextScale.now
            case .row: QueueList.rowHeight
            }
        }
        var entryID: UUID? { if case .row(let entry, let source) = self, source != nil { entry.id } else { nil } }
    }

    private struct Drag {
        let id: UUID
        /// Where in the row you grabbed it.
        let grab: CGFloat
        /// The slot (of those not being dragged) it would go in front of.
        var target: Int
        /// How far down the list was when you picked it up.
        let scrolled: CGFloat
    }

    /// What changes with every movement. Only the song in your hand looks at it: with the list doing so, all rows were made anew each time,
    /// and sorting stuttered.
    @MainActor @Observable final class Motion {
        /// Where the lifted song is.
        var lifted: CGFloat = 0
        /// Pointer position inside the visible area.
        @ObservationIgnored var pointer: CGFloat = 0
        /// How far the list is scrolled.
        @ObservationIgnored var offset: CGFloat = 0
    }
    private struct Follows: ViewModifier {
        let motion: Motion, lifted: Bool, y: CGFloat
        func body(content: Content) -> some View { content.offset(y: lifted ? motion.lifted : y) }
    }
    @State private var motion = Motion()

    private var player: Player { .shared }
    @State private var drag: Drag?
    /// Put back with Escape: the rest of this drag does nothing.
    @State private var cancelled = false
    /// On its way back, above the others.
    @State private var returning: UUID?
    #if os(macOS)
    @GestureState private var holding = false
    #endif
    @State private var selection: Set<UUID> = []
    @State private var anchor: UUID?
    @State private var scroll = ScrollPosition(edge: .top)
    /// Roughly, for which rows have to exist.
    @State private var seen: CGFloat = 0
    private var offset: CGFloat { motion.offset }
    @State private var viewport: CGFloat = 600
    /// Kept free above the first row. The list counts from below it when it's told where to go, but not when it tells where it is.
    @State private var inset: CGFloat = 0
    @State private var edgeScroll: Task<Void, Never>?
    @FocusState private var focused: Bool
    #if os(iOS)
    @State private var touch = TouchLog()
    /// Not observed: rows only ask it when they're touched.
    private final class TouchLog {
        var isScrolling = false, ended = Date.distantPast
        /// A finger that stops the list, or just moved it, doesn't mean the song under it.
        var isBusy: Bool { isScrolling || Date().timeIntervalSince(ended) < 0.25 }
    }
    #endif

    /// Autoplay's songs, as long as something else repeats.
    private func waits(_ slot: Slot) -> Bool {
        guard player.repeatMode != .off else { return false }
        switch slot {
        case .title(_, _, _, .autoplay), .row(_, .autoplay): return true
        default: return false
        }
    }

    private var slots: [Slot] {
        // The song itself is right above or below the list already.
        guard player.current != nil else { return [] }
        var all: [Slot] = []
        func add(_ source: Player.Source, _ name: String, _ empty: String?) {
            let entries = player.upcoming(source)
            guard !entries.isEmpty || empty != nil else { return }
            all.append(.title(source.rawValue, name, detail: nil, source))
            if entries.isEmpty, let empty { all.append(.hint(empty, source)) }
            all += entries.map { .row($0, source) }
        }
        #if os(macOS)
        let hint = say("Drag songs here, or use Play Next anywhere.")
        #else
        let hint = say("Songs you add with Play Next or Add to Queue come here.")
        #endif
        add(.user, say("Up Next"), hint)
        add(.past, say("Played Earlier"), nil)
        add(.context, (player.radio == nil ? player.contextTitle.map { say("From \($0)") } : player.contextTitle) ?? say("Then"),
            player.radio == nil ? nil : player.autoplayFoundNothing ? say("Nothing similar found in your library.") : say("Looking for similar music…"))
        // Only while it's on (it's switched in the menu above): the heading comes and goes with its songs.
        if player.autoplay, player.radio == nil {
            all.append(.title("autoplay", say("Autoplay"), detail: player.continuesArtist ? say("More by this artist, then similar music") : say("Like the songs you chose last"), .autoplay))
            let found = player.upcoming(.autoplay)
            if found.isEmpty, player.upcoming.isEmpty, player.repeatMode == .off { all.append(.hint(player.autoplayFoundNothing ? say("Nothing similar found in your library.") : say("Looking for similar music…"), nil)) }
            all += found.map { .row($0, .autoplay) }
        }
        return all
    }

    var body: some View {
        let slots = slots
        if slots.isEmpty {
            ContentUnavailableView("Nothing Playing", systemImage: "music.note.list", description: Text("Play something and it shows up here."))
        } else {
            let layout = place(slots)
            ScrollView {
                ZStack(alignment: .top) {
                    Color.clear.frame(height: layout.height)
                    ForEach(layout.items, id: \.slot.id) { item in
                        let lifted = drag != nil && item.slot.entryID == drag?.id
                        view(item.slot)
                            .opacity(waits(item.slot) ? 0.38 : 1).animation(.smooth(duration: 0.35), value: waits(item.slot))
                            .frame(height: item.slot.height)
                            .scaleEffect(lifted ? 1.025 : 1)
                            .modifier(Follows(motion: motion, lifted: lifted, y: item.y))
                            .zIndex(lifted || returning != nil && item.slot.entryID == returning ? 1 : 0)
                            // The lifted song sticks to the pointer, the others glide aside.
                            .animation(lifted ? nil : .spring(response: 0.3, dampingFraction: 0.82), value: item.y)
                            .transition(.opacity)
                    }
                }
                .padding(.bottom, listEnd)
            }
            .swipeableRows()
            .coordinateSpace(.named("queue"))
            .scrollPosition($scroll)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
                motion.offset = rect.minY
                if abs(rect.minY - seen) > 200 { seen = rect.minY }
                if viewport != rect.height { viewport = rect.height }
                if drag != nil { retarget() }
            }
            #if os(iOS)
            .scrollDisabled(drag != nil)
            .onScrollPhaseChange { _, phase in
                let moves = phase == .interacting || phase == .decelerating
                if touch.isScrolling, !moves { touch.ended = Date() }
                touch.isScrolling = moves
            }
            #else
            .focusable().focusEffectDisabled().focused($focused)
            .onDeleteCommand { remove(selection) }
            // Let go, or taken away by the system.
            .onChange(of: holding) { if !holding { cancelled = false; cancel() } }
            #endif
            .onChange(of: player.queue.map(\.id)) { _, ids in
                // The song started playing while it was being dragged.
                if let drag, !player.upcoming.contains(where: { $0.id == drag.id }) { cancel() }
                selection.formIntersection(ids)
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, top in inset = top }
            .onDisappear { cancel() }
        }
    }

    // MARK: Layout

    private struct Placed { let slot: Slot; let y: CGFloat }

    /// Rows near the visible part with their positions, leaving a gap where the dragged song would land.
    private func place(_ slots: [Slot]) -> (items: [Placed], height: CGFloat) {
        var items: [Placed] = []
        let window = (seen - 600)...(seen + viewport + 600)
        var y: CGFloat = 0, k = 0
        for slot in slots {
            if let drag, slot.entryID == drag.id {
                items.append(Placed(slot: slot, y: 0))
                continue
            }
            if let drag, k == drag.target { y += Self.rowHeight }
            if window.contains(y) || window.contains(y + slot.height) || returning != nil && slot.entryID == returning { items.append(Placed(slot: slot, y: y)) }
            y += slot.height
            k += 1
        }
        if let drag, k == drag.target { y += Self.rowHeight }
        return (items, y)
    }

    /// Follows the pointer up and down only, and never leaves the part that can be sorted.
    private func top(_ drag: Drag, _ slots: [Slot]) -> CGFloat {
        let first = slots.prefix(1).reduce(0) { $0 + $1.height }
        let last = slots.reduce(0) { $0 + $1.height } - Self.rowHeight
        let wanted = offset + motion.pointer - drag.grab
        // A little give at both ends instead of a hard stop.
        if wanted < first { return first - min((first - wanted) * 0.15, 10) }
        if wanted > last { return last + min((wanted - last) * 0.15, 10) }
        return wanted
    }

    private func retarget() {
        guard var now = drag else { return }
        let slots = slots
        let y = top(now, slots)
        if motion.lifted != y { motion.lifted = y }
        var best = now.target, distance = CGFloat.infinity, current = CGFloat.infinity, at: CGFloat = 0
        let others = slots.filter { $0.entryID != now.id }
        for k in 0...others.count {
            // Behind the "Up Next" title at the earliest.
            if k >= 1, abs(at - y) < distance { best = k; distance = abs(at - y) }
            if k == now.target { current = abs(at - y) }
            if k < others.count { at += others[k].height }
        }
        // Clearly closer, or two neighbours would keep swapping on the line between them.
        guard best != now.target, current - distance > 8 else { return }
        now.target = best
        drag = now
        Haptics.tick()
    }

    // MARK: Dragging

    #if os(macOS)
    private func dragGesture(_ entry: Player.Entry) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("queue"))
            .updating($holding) { _, holding, _ in holding = true }
            .onChanged { follow(entry, from: $0.startLocation.y, to: $0.location.y) }
            .onEnded { _ in if drag?.id == entry.id { finish() } }
    }
    #else
    /// Picked up after a short hold. Anything quicker is scrolling, also when it starts on the handle.
    private func hold(_ entry: Player.Entry) -> HoldDrag {
        HoldDrag(began: { if drag == nil { begin(entry, at: $0) } }, moved: { follow(entry, from: $0, to: $0) }, ended: { if drag?.id == entry.id { finish() } })
    }
    #endif

    private func follow(_ entry: Player.Entry, from start: CGFloat, to y: CGFloat) {
        guard !cancelled else { return }
        if drag == nil { begin(entry, at: start) }
        guard drag?.id == entry.id else { return }
        motion.pointer = y
        retarget()
        scrollAtEdges()
    }

    /// Without a position it was picked up in its middle.
    private func begin(_ entry: Player.Entry, at pointer: CGFloat?) {
        let slots = slots
        guard let i = slots.firstIndex(where: { $0.entryID == entry.id }) else { return }
        let y = slots[..<i].reduce(0) { $0 + $1.height }
        let pointer = pointer ?? y - offset + Self.rowHeight / 2
        motion.pointer = pointer; motion.lifted = y
        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
            drag = Drag(id: entry.id, grab: offset + pointer - y, target: i, scrolled: offset)
            selection = []
        }
        returning = nil
        DragCancel.shared.began(putBack)
        Haptics.lift()
    }

    private func finish() {
        guard let drag else { return }
        DragCancel.shared.ended()
        edgeScroll?.cancel(); edgeScroll = nil
        let before = slots.filter { $0.entryID != drag.id }.prefix(drag.target)
        // The section it landed in, and how many of that section's songs come before it.
        var source = Player.Source.user, position = 0
        for slot in before {
            switch slot {
            case .title(_, _, _, let section): if let section { source = section; position = 0 }
            case .row(_, let section): if section != nil { position += 1 }
            case .hint: break
            }
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
            self.drag = nil
            player.place(drag.id, in: source, at: position)
        }
        Haptics.drop()
    }

    private func cancel() {
        edgeScroll?.cancel(); edgeScroll = nil
        guard drag != nil else { return }
        DragCancel.shared.ended()
        withAnimation(.smooth(duration: 0.25)) { drag = nil }
    }

    private func putBack() {
        guard let drag else { return }
        cancelled = true
        edgeScroll?.cancel(); edgeScroll = nil
        returning = drag.id
        let home = slots.prefix { $0.entryID != drag.id }.reduce(0) { $0 + $1.height }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            self.drag = nil
            // Its place may be out of sight by now.
            if home < offset + inset || home + Self.rowHeight > offset + viewport - below { scroll.scrollTo(y: drag.scrolled + inset) }
        } completion: { if returning == drag.id { returning = nil } }
        Haptics.tick()
    }

    /// Holding a song near the top or bottom scrolls, faster the closer it gets.
    private func scrollAtEdges() {
        guard edgeScroll == nil else { return }
        edgeScroll = Task {
            var from: CGFloat = -1, misses = 0, way = 0.0
            while !Task.isCancelled, let drag {
                let zone: CGFloat = 56
                let top = zone + above, bottom = viewport - zone - below
                let speed = motion.pointer < top ? motion.pointer - top : motion.pointer > bottom ? motion.pointer - bottom : 0
                if speed != 0 {
                    let end = max(-inset, slots.reduce(0) { $0 + $1.height } + listEnd - viewport)
                    let new = min(max(offset + min(max(speed, -70), 70) * 0.16, -inset), end)
                    // The list didn't follow: it's at its end. Asking again would make it tremble.
                    if speed.sign != way.sign || abs(offset - from) > 0.5 { misses = 0 } else { misses += 1 }
                    from = offset; way = speed
                    if abs(new - offset) > 0.5, misses < 8 { scroll.scrollTo(y: new + inset) }
                } else { misses = 0 }
                try? await Task.sleep(for: .milliseconds(16))
            }
            edgeScroll = nil
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func view(_ slot: Slot) -> some View {
        switch slot {
        case .title(_, let text, let detail, let source): title(text, detail: detail, source: source)
        case .hint(let text, _):
            Text(text).font(.scaled(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, margin)
        case .row(_, nil): EmptyView()
        case .row(let entry, _?):
            let lifted = drag?.id == entry.id
            Group {
                #if os(macOS)
                QueueRow(entry: entry, remove: { remove([entry.id]) }, play: { player.jump(to: entry) }, menu: AnyView(menu(entry)), click: { if $0 == 2 { player.jump(to: entry) } else { select(entry) } },
                         chosen: selection.contains(entry.id) ? selection.count : 0)
                    .equatable()
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(selection.contains(entry.id) ? 0.12 : 0)).padding(.horizontal, 10))
                    .background { if lifted { lift } }
                    .gesture(dragGesture(entry))
                #else
                QueueRow(entry: entry, tap: { if !touch.isBusy, drag == nil { Haptics.tap(); player.jump(to: entry) } }, press: AnyView(menu(entry)), handle: hold(entry), isLifting: drag != nil)
                    .equatable()
                    .background { if lifted { lift } }
                    .modifier(SwipePills(queueing: SwipeChoice(title: say("Move to Front"), symbol: "text.line.first.and.arrowtriangle.forward", color: .indigo) { withAnimation(.smooth(duration: 0.3)) { player.promote([entry.id], first: true) } },
                                         trailing: SwipeChoice(title: say("Remove from Queue"), symbol: "minus.circle", color: .red) { remove([entry.id]) },
                                         // Kept off the screen's edge, as in History and every other list.
                                         margin: margin, isAllowed: { !touch.isBusy && drag == nil }))
                #endif
            }
            #if os(macOS)
            .contextMenu { menu(entry) }
            #endif
            .accessibilityElement(children: .combine)
            .accessibilityAction { player.jump(to: entry) }
            .accessibilityAction(named: "Remove from Queue") { remove([entry.id]) }
            .accessibilityAction(named: "Move to Front") { player.promote([entry.id], first: true) }
        }
    }

    private var lift: some View {
        Color.clear
            .glassEffect(.regular, in: .rect(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
            .padding(.horizontal, 10)
            .transition(.opacity)
    }

    private func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        Haptics.drop()
        withAnimation(.smooth(duration: 0.28)) { player.remove(ids); selection.subtract(ids) }
    }

    #if os(macOS)
    /// Click, ⌘-click and ⇧-click, as in any Mac list.
    private func select(_ entry: Player.Entry) {
        focused = true
        let keys = NSEvent.modifierFlags
        let order = player.upcoming.map(\.id)
        if keys.contains(.shift), let anchor, let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: entry.id) {
            selection = Set(order[min(a, b)...max(a, b)])
            return
        }
        if keys.contains(.command) { selection.formSymmetricDifference([entry.id]) } else { selection = [entry.id] }
        anchor = entry.id
    }
    #endif

    /// Acts on the whole selection when the clicked song is part of it.
    @ViewBuilder
    private func menu(_ entry: Player.Entry) -> some View {
        let ids = selection.contains(entry.id) ? selection : [entry.id]
        Button("Play Now", systemImage: "play") { player.jump(to: entry) }
        if ids.count == 1 { MixItem(song: entry.track, entry: entry) }
        Button("Move to Front", systemImage: "arrow.up.to.line") { withAnimation { player.promote(ids, first: true) } }
        Button("Move to End of Up Next", systemImage: "arrow.down.to.line") { withAnimation { player.promote(ids, first: false) } }
        Button(ids.count > 1 ? "Remove \(ids.count) Songs" : "Remove from Queue", systemImage: "minus.circle") { remove(ids) }
        if ids.count == 1 { Divider(); ItemMenu(item: entry.track, inQueue: true) }
    }

    private func title(_ text: String, detail: String?, source: Player.Source?) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 1) {
                Text(text).font(.scaled(size: 13, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                if let detail { Text(detail).font(.scaled(size: 10.5)).foregroundStyle(.secondary) }
            }
            Spacer()
            if let source, source != .autoplay, !player.upcoming(source).isEmpty {
                Button { Haptics.drop(); withAnimation(.smooth(duration: 0.28)) { player.clear(source) } } label: { Text("Clear").padding(12).contentShape(Rectangle()).padding(-12) }
                    .buttonStyle(.plain).font(.scaled(size: 12)).foregroundStyle(.secondary)
                    .accessibilityLabel("Clear \(text)")
            }
        }
        .padding(.horizontal, margin).padding(.bottom, 6)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

private struct QueueRow: View, @MainActor Equatable {
    /// What it does always concerns its own song, so only this decides whether it has to be made anew.
    static func == (a: QueueRow, b: QueueRow) -> Bool { a.entry == b.entry && a.isCurrent == b.isCurrent && a.chosen == b.chosen && a.isLifting == b.isLifting }
    let entry: Player.Entry
    var isCurrent = false
    var remove: (() -> Void)?
    var play: (() -> Void)?
    var menu: AnyView?
    var tap: (() -> Void)?
    /// Opens when you hold the row, except on the handle: holding that means moving.
    var press: AnyView?
    #if os(iOS)
    var handle: HoldDrag?
    #endif
    #if os(macOS)
    /// One click, or the second one of a double click. Counted here: with a gesture for two, the system holds every button in the row back
    /// until it's sure that no second click is coming, and removing a song took most of a second.
    var click: ((Int) -> Void)?
    @State private var clicked = 0.0
    @State private var overButtons = false
    #endif
    /// How many songs are chosen, if it's one of them: its menu is for all of them.
    var chosen = 0
    var isLifting = false
    @State private var hovering = AppInfo.pretendsHover
    @State private var touched = AppInfo.pretendsHover
    #if os(macOS)
    private let isTouch = false
    #else
    private let isTouch = true
    #endif

    var body: some View {
        HStack(spacing: 11) {
            if let press { main.onTapGesture { tap?() }.itemMenu { press } } else { main }
            #if os(iOS)
            if let handle {
                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                    .frame(width: 34, height: 44).contentShape(Rectangle())
                    .gesture(HoldPan(drag: handle))
                    .accessibilityHidden(true)
                    .padding(.trailing, -8)
            }
            #endif
        }
        .padding(.horizontal, margin)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering = $0; if $0 { touched = true } }
        #if os(macOS)
        .simultaneousGesture(TapGesture().onEnded {
            guard let click, !overButtons else { return }
            let now = ProcessInfo.processInfo.systemUptime, isSecond = now - clicked < NSEvent.doubleClickInterval
            clicked = isSecond ? 0 : now
            click(isSecond ? 2 : 1)
        }, isEnabled: click != nil)
        #endif
    }

    private var main: some View {
        HStack(spacing: 11) {
            Artwork(path: entry.track.thumb, pixels: 120, shape: .rounded(6)).frame(width: 40, height: 40)
                .overlay {
                    if hovering, let play {
                        Button { Haptics.tap(); play() } label: {
                            Image(systemName: "play.fill").font(.scaled(size: 13)).foregroundStyle(.white).frame(width: 40, height: 40)
                                .background(.black.opacity(0.5), in: .rect(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain).help("Play").accessibilityLabel("Play").transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.14), value: hovering)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.track.title).font(.scaled(size: rowFont, weight: isCurrent ? .semibold : .medium))
                Text(entry.track.artistName).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            // One spot of fixed width: the time and the buttons fade into each other and nothing else moves.
            ZStack(alignment: .trailing) {
                HStack(spacing: 6) {
                    if isReady { DownloadIcon(filled: true).frame(width: 11, height: 11).foregroundStyle(.tertiary).help("Downloaded").accessibilityLabel("Downloaded") }
                    if !isTouch { Text(entry.track.seconds.clock).font(.scaled(size: 11).monospacedDigit()).foregroundStyle(.secondary) }
                }
                .padding(.trailing, isTouch && menu != nil ? 38 : 0)
                .opacity(showsButtons ? 0 : 1)
                // Stays once it exists, or an open menu would close when the pointer leaves the row.
                if touched || isTouch {
                    HStack(spacing: 2) {
                        if let remove {
                            Button("Remove", systemImage: "xmark", action: remove).labelStyle(.iconOnly).buttonStyle(.plain)
                                .font(.scaled(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 26, height: 26).contentShape(Rectangle()).help("Remove from the queue")
                        }
                        if let menu {
                            Menu { menu } label: { Image(systemName: "ellipsis").frame(width: isTouch ? 34 : 26, height: 34).contentShape(Rectangle()) }
                                .buttonStyle(.plain).menuIndicator(.hidden).help("More").accessibilityLabel("More")
                        }
                    }
                    .opacity(showsButtons || isTouch ? 1 : 0)
                    #if os(macOS)
                    .onHover { overButtons = $0 }
                    #endif
                }
            }
            .frame(width: 58, alignment: .trailing)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var showsButtons: Bool { hovering && (menu != nil || remove != nil) }

    private var isReady: Bool {
        if isCurrent { return false }
        if Downloads.shared.local(entry.track) != nil { return true }
        guard let name = LibraryStore.shared.client?.cacheName(for: entry.track) else { return false }
        return Preloader.shared.ready.contains(name)
    }
}
