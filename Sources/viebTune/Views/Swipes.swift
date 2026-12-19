import SwiftUI

/// What swiping a row does, the same in every list. To the right: add it to the queue, with nothing beside it, so pulling far enough is all it takes. To the left: keep it, or take it away.
/// Ours instead of the system's: those want a long pull on iPhone and cut their buttons off where the row begins. On the Mac they took scrolling away from the page whenever
/// two fingers started a pixel sideways, and even from whatever lay on top of it.
struct RowSwipes: ViewModifier {
    let item: Item
    /// The playlist the song is shown in.
    var playlist: Item?
    /// For rows that reach from edge to edge: the pills keep the same distance as what's in the row.
    var margin: CGFloat = 0
    private var player: Player { .shared }
    private var store: LibraryStore { .shared }
    private var downloads: Downloads { .shared }

    private var leavesPlaylist: Bool { playlist?.smart == false && (item.playlistItemID != nil || item.playlistEntry != nil) }

    private func withSongs(_ action: @escaping ([Item]) -> Void) {
        if item.kind == .track { return action([item]) }
        Task { do { action(try await store.tracks(for: item)) } catch { store.notice = error.localizedDescription } }
    }

    private var queueing: SwipeChoice { SwipeChoice(title: "Add to Queue", symbol: "text.line.last.and.arrowtriangle.forward", color: Color.sky) { withSongs(player.addToQueue) } }
    private var removal: SwipeChoice? {
        guard leavesPlaylist, let playlist else { return nil }
        return SwipeChoice(title: "Remove from Playlist", symbol: "minus.circle", color: .red) { store.remove(item, from: playlist) }
    }
    private var download: SwipeChoice {
        switch downloads.state(of: item) {
        case .none: SwipeChoice(title: "Download", symbol: "arrow.down", color: .blue) { downloads.add(item) }
        case .failed: SwipeChoice(title: "Try Download Again", symbol: "arrow.clockwise", color: .blue) { downloads.add(item) }
        case .loading: SwipeChoice(title: "Cancel Download", symbol: "xmark", color: .gray) { downloads.remove(item) }
        case .done: SwipeChoice(title: "Remove Download", symbol: "trash", color: .red) { Navigator.shared.prompt = .ask(.removeDownload(item)) }
        }
    }
    private var isSwipeable: Bool { [.track, .album, .artist, .playlist, .collection].contains(item.kind) }

    @ViewBuilder func body(content: Content) -> some View {
        if isSwipeable { content.modifier(SwipePills(queueing: queueing, download: download, removal: removal, margin: margin)) } else { content }
    }
}

struct SwipeChoice: Identifiable { let title: String, symbol: String, color: Color; let run: () -> Void; var id: String { title } }

/// The swipes themselves: one thing to the right, one or two to the left.
struct SwipePills: ViewModifier {
    let queueing: SwipeChoice, download: SwipeChoice
    var removal: SwipeChoice?
    var margin: CGFloat = 0
    /// Not while the list is doing something else.
    var isAllowed: () -> Bool = { true }

    #if os(macOS)
    @Environment(\.isInFront) private var isInFront
    private static let enough: CGFloat = 64, slot: CGFloat = 54, gap: CGFloat = 8, full: CGFloat = 28, icon: CGFloat = 13
    #else
    private static let enough: CGFloat = 58, slot: CGFloat = 62, gap: CGFloat = 10, full: CGFloat = 42, icon: CGFloat = 17
    #endif
    /// How far the row has moved. The finger leads, and past the point where it counts the row follows more slowly.
    @State private var x: CGFloat = 0
    @State private var start: CGFloat = 0
    @State private var armed = false
    /// Which side's pill is there, until the row is back in its place: it shrinks along with it.
    @State private var side = HorizontalAlignment?.none
    @State private var id = UUID()
    private var open: OpenRow { .shared }

    func body(content: Content) -> some View {
        content
            .overlay { if open.id == id { Color.clear.contentShape(Rectangle()).onTapGesture { close() } } }
            .offset(x: x)
            .background(alignment: .leading) { if side == .leading { pill(queueing, room: x - Self.gap, edge: .leading).padding(.leading, margin) } }
            .background(alignment: .trailing) { if side == .trailing { left.padding(.trailing, margin) } }
            #if os(iOS)
            .gesture(SidewaysPan(isAllowed: isAllowed, began: began, moved: moved, ended: ended))
            #else
            .background { SwipeGround(isInFront: isInFront, began: began, moved: moved, ended: ended) }
            #endif
            .onChange(of: open.id) { old, new in if old == id, new != id { goHome() } }
            .accessibilityAction(named: queueing.title) { queueing.run() }
            .accessibilityAction(named: download.title) { download.run() }
    }
    private static let home = Animation.spring(response: 0.36, dampingFraction: 0.82)

    @ViewBuilder private var left: some View {
        if let removal {
            // Two to choose from: these stay open to be tapped.
            let room = (-x - Self.gap * 2) / 2
            HStack(spacing: Self.gap) {
                Button { close(); Haptics.drop(); download.run() } label: { pill(download, room: room, edge: .trailing, always: true) }
                Button { close(); Haptics.drop(); removal.run() } label: { pill(removal, room: room, edge: .trailing, always: true) }
            }
            .buttonStyle(.plain)
        } else { pill(download, room: -x - Self.gap, edge: .trailing) }
    }

    /// It grows out of the edge and always keeps its distance from the song, so nothing ever cuts through it.
    private func pill(_ choice: SwipeChoice, room: CGFloat, edge: HorizontalAlignment, always: Bool = false) -> some View {
        let full = Self.full, width = max(room, full), small = min(max(room, 0) / full, 1), on = always || armed
        return Capsule().fill(choice.color.opacity(on ? 1 : 0.55))
            .overlay { Image(systemName: choice.symbol).font(.system(size: Self.icon, weight: .semibold)).foregroundStyle(.white).scaleEffect(on ? 1.12 : 0.92) }
            .frame(width: width, height: full)
            .scaleEffect(small, anchor: edge == .leading ? .leading : .trailing)
            .opacity(Double(small))
            .frame(width: max(room, 0), alignment: edge == .leading ? .leading : .trailing)
            .animation(.spring(response: 0.28, dampingFraction: 0.6), value: on)
            .accessibilityLabel(choice.title)
    }

    private func began() { start = x; if open.id != id { open.id = nil } }

    private func moved(_ by: CGFloat) {
        let raw = start + by, stays = raw < 0 && removal != nil
        let free = stays ? Self.slot * 2 : Self.enough + 26
        x = abs(raw) <= free ? raw : (raw < 0 ? -1 : 1) * (free + (abs(raw) - free) * 0.4)
        side = raw >= 0 ? .leading : .trailing
        let now = !stays && abs(raw) >= Self.enough
        if now != armed { armed = now; if now { Haptics.drop() } else { Haptics.tick() } }
    }

    private func ended(_ by: CGFloat, _ speed: CGFloat) {
        let raw = start + by
        defer { armed = false }
        if raw < 0, removal != nil {
            if raw + speed * 0.1 < -Self.slot { open.id = id; withAnimation(Self.home) { x = -Self.slot * 2 } } else { close() }
            return
        }
        if armed { (raw > 0 ? queueing : download).run() }
        close()
    }

    private func close() { if open.id == id { open.id = nil }; goHome() }
    private func goHome() { withAnimation(Self.home) { x = 0 } completion: { if x == 0 { side = nil } } }
}

/// The one row whose buttons are showing.
@MainActor @Observable final class OpenRow { static let shared = OpenRow(); var id: UUID? }

#if os(macOS)
/// Where a row is, for two fingers going sideways over it. `ScrollStart` asks for it once it's clear that they do.
struct SwipeGround: NSViewRepresentable {
    final class Place: NSView {
        var isInFront = true
        var began: () -> Void = {}, moved: (CGFloat) -> Void = { _ in }, ended: (CGFloat, CGFloat) -> Void = { _, _ in }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { SwipeGround.all.remove(self) } else { SwipeGround.all.add(self) } }
    }
    @MainActor private static let all = NSHashTable<Place>.weakObjects()
    @MainActor static func under(_ event: NSEvent) -> Place? {
        guard let window = event.window, window.attachedSheet == nil, !SidebarMaterial.isUnderPointer else { return nil }
        // Rows behind the play bar aren't meant.
        let besidePanel = Navigator.shared.panel == .none || event.locationInWindow.x < window.frame.width - 340
        if besidePanel, event.locationInWindow.y < PlayerBar.height { return nil }
        return all.allObjects.first { row in
            guard row.isInFront, row.window === window else { return false }
            let point = row.convert(event.locationInWindow, from: nil)
            // What's visible isn't cut to the row itself.
            return row.bounds.contains(point) && row.visibleRect.contains(point)
        }
    }
    let isInFront: Bool, began: () -> Void, moved: (CGFloat) -> Void, ended: (CGFloat, CGFloat) -> Void
    func makeNSView(context: Context) -> Place { let place = Place(); updateNSView(place, context: context); return place }
    func updateNSView(_ place: Place, context: Context) { place.isInFront = isInFront; place.began = began; place.moved = moved; place.ended = ended }
}
#endif

#if os(iOS)

/// Sideways only, and decided at the first movement: everything else is left to scrolling. Going back from the edge of the screen still works.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let isAllowed: () -> Bool
    let began: () -> Void, moved: (CGFloat) -> Void, ended: (CGFloat, CGFloat) -> Void

    final class Pan: UIPanGestureRecognizer {
        private weak var held: UIGestureRecognizer?
        func holdBack() {
            var at: UIResponder? = view
            while let here = at, !(here is UIViewController) { at = here.next }
            guard let pop = (at as? UIViewController)?.navigationController?.interactiveContentPopGestureRecognizer, pop.isEnabled else { return }
            pop.isEnabled = false
            held = pop
        }
        override func reset() { super.reset(); held?.isEnabled = true; held = nil }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isAllowed: () -> Bool = { true }
        /// On a row, the system's swipe back from anywhere would hold on to the finger until it's lifted. It steps aside until this touch is over.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard touch.location(in: nil).x >= 24 else { return false }
            (recognizer as? Pan)?.holdBack()
            return true
        }
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: nil)
            return abs(speed.x) > abs(speed.y) * 1.5 && isAllowed()
        }
        /// Scrolling and the swipe back wait until it's clear that this isn't for the row.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            if other is UIScreenEdgePanGestureRecognizer { return false }
            return other is UIPanGestureRecognizer || ["Pop", "Dismiss", "Swipe"].contains { String(describing: type(of: other)).contains($0) }
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = Pan()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.isAllowed = isAllowed
        return pan
    }
    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.isAllowed = isAllowed }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let by = pan.translation(in: nil).x
        switch pan.state {
        case .began: began(); moved(by)
        case .changed: moved(by)
        case .ended: ended(by, pan.velocity(in: nil).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}
#endif

extension Color {
    /// Light blue: for what's put in the queue and what's downloaded.
    static let sky = Color(red: 0.31, green: 0.73, blue: 1)
}

extension View {
    /// On a page whose rows can be swiped: only one is open at a time, and scrolling closes it.
    func swipeableRows() -> some View { onScrollPhaseChange { _, phase in if phase != .idle, OpenRow.shared.id != nil { OpenRow.shared.id = nil } } }
}

#if os(iOS)
/// What a handle does with the song it belongs to. Heights are in the list called "queue".
struct HoldDrag { let began: (CGFloat) -> Void, moved: (CGFloat) -> Void, ended: () -> Void }

/// Picks something up after a short hold. The system's own recognizer: as long as it hasn't, the finger can scroll the list from there as from anywhere else.
struct HoldPan: UIGestureRecognizerRepresentable {
    let drag: HoldDrag
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 0.2
        hold.allowableMovement = 8
        return hold
    }
    func handleUIGestureRecognizerAction(_ hold: UILongPressGestureRecognizer, context: Context) {
        let y = context.converter.location(in: .named("queue")).y
        switch hold.state {
        case .began: drag.began(y)
        case .changed: drag.moved(y)
        case .ended, .cancelled, .failed: drag.ended()
        default: break
        }
    }
}
#endif
