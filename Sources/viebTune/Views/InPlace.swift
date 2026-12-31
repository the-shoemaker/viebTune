import SwiftUI
import UniformTypeIdentifiers

/// A list whose entries can be dragged to another place, right on the page.
struct InPlace {
    /// The entries that were dragged (all chosen ones, if it's one of them), and the one they're put before or after.
    let move: @MainActor (_ ids: [String], _ target: String, _ after: Bool) -> Void

    /// What's under way, as only the one who lets go of it is told what it is.
    @MainActor static var dragged: (list: UUID, id: String)?

    /// The new order, or nil if nothing would change.
    static func moved<Entry>(_ all: [Entry], _ ids: [String], _ target: String, _ after: Bool, id: (Entry) -> String) -> [Entry]? {
        let moving = Set(ids)
        guard !moving.contains(target) else { return nil }
        let taken = all.filter { moving.contains(id($0)) }
        var rest = all.filter { !moving.contains(id($0)) }
        guard !taken.isEmpty, let at = rest.firstIndex(where: { id($0) == target }) else { return nil }
        rest.insert(contentsOf: taken, at: after ? at + 1 : at)
        return zip(rest, all).contains { id($0) != id($1) } ? rest : nil
    }
}

extension EnvironmentValues {
    /// Set by a page whose list is in its own order and may be changed.
    @Entry var inPlace: InPlace?
}

/// Lets an entry be dragged: to another place in its list if that's sorted by hand, and on the Mac to a playlist in the sidebar.
struct Draggable: ViewModifier {
    /// The list it's in, if things can be moved there.
    let list: UUID?
    let id: String
    /// What a playlist in the sidebar gets to know.
    let key: String
    /// Beside each other, not below each other.
    var across = false
    /// The gap between two of them, which the line stands in the middle of.
    var gap: CGFloat = 0
    /// Under the pointer. A list without an order of its own only needs it then: thousands of them slow scrolling down.
    var isTouched = false
    @Environment(\.inPlace) private var place
    /// Before (false) or after (true) this one.
    @State private var side: Bool?
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        if let place, let list {
            content
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .overlay(alignment: side == true ? (across ? .trailing : .bottom) : (across ? .leading : .top)) {
                    if let side {
                        Capsule().fill(.tint).frame(width: across ? 3 : nil, height: across ? nil : 3)
                            .offset(x: across ? (side ? 1 : -1) * (gap / 2 + 1.5) : 0, y: across ? 0 : side ? 1.5 : -1.5)
                            .transition(.opacity).allowsHitTesting(false)
                    }
                }
                .onDrag { InPlace.dragged = (list, id); Haptics.lift(); DragScroll.shared.began(); return NSItemProvider(object: "plex:\(key)" as NSString) }
                .onDrop(of: [.plainText, .utf8PlainText], delegate: Drop(id: id, list: list, place: place, size: size, across: across, side: $side))
        } else if isTouched, !Platform.isTouch { content.draggable("plex:\(key)") } else { content }
    }

    private struct Drop: DropDelegate {
        let id: String, list: UUID, place: InPlace, size: CGSize, across: Bool
        @Binding var side: Bool?
        private var isMine: Bool { InPlace.dragged?.list == list }
        private func find(_ info: DropInfo) -> Bool? {
            guard isMine, InPlace.dragged?.id != id else { return nil }
            return across ? info.location.x > size.width / 2 : info.location.y > size.height / 2
        }
        private func show(_ new: Bool?) { if side != new { if new != nil { Haptics.tick() }; withAnimation(.easeOut(duration: 0.12)) { side = new } } }
        func validateDrop(info: DropInfo) -> Bool { isMine }
        func dropEntered(info: DropInfo) { show(find(info)) }
        func dropUpdated(info: DropInfo) -> DropProposal? { show(find(info)); return DropProposal(operation: .move) }
        func dropExited(info: DropInfo) { show(nil) }
        func performDrop(info: DropInfo) -> Bool {
            let after = find(info)
            show(nil); DragScroll.shared.ended()
            guard let after, let dragged = InPlace.dragged else { return false }
            InPlace.dragged = nil
            let chosen = SongSelection.shared
            let ids = chosen.has(dragged.id, in: list) ? Array(chosen.ids) : [dragged.id]
            Haptics.drop()
            place.move(ids, id, after)
            return true
        }
    }
}

/// While something is dragged on the Mac, the page scrolls on near its upper and lower edge. iPhone and iPad do that themselves.
@MainActor final class DragScroll {
    static let shared = DragScroll()
    #if os(macOS)
    private var timer: Timer?
    func began() {
        guard timer == nil else { return }
        timer = Timer(timeInterval: 1 / 60, repeats: true) { _ in MainActor.assumeIsolated { DragScroll.shared.look() } }
        RunLoop.main.add(timer!, forMode: .common)
    }
    func ended() { timer?.invalidate(); timer = nil }
    private func look() {
        guard NSEvent.pressedMouseButtons & 1 == 1 else { return ended() }
        let pointer = NSEvent.mouseLocation
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true && $0.frame.contains(pointer) }), let content = window.contentView,
              let scroll = content.hitTest(content.superview?.convert(window.convertPoint(fromScreen: pointer), from: nil) ?? .zero)?.enclosingScrollView, let page = scroll.documentView else { return }
        let seen = window.convertToScreen(scroll.convert(scroll.bounds, to: nil)), reach: CGFloat = 70
        // Under the title bar at the top, over the player at the bottom.
        let top = seen.maxY - scroll.contentInsets.top - pointer.y, bottom = pointer.y - seen.minY - scroll.contentInsets.bottom
        let speed = top < reach ? -(reach - max(top, 0)) / reach : bottom < reach ? (reach - max(bottom, 0)) / reach : 0
        guard speed != 0 else { return }
        let bounds = scroll.contentView.bounds, lowest = max(page.frame.height - bounds.height + scroll.contentInsets.bottom, -scroll.contentInsets.top)
        let y = min(max(bounds.minY + speed * abs(speed) * 16, -scroll.contentInsets.top), lowest)
        guard abs(y - bounds.minY) > 0.01 else { return }
        scroll.contentView.setBoundsOrigin(NSPoint(x: bounds.minX, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
    }
    #else
    func began() {}
    func ended() {}
    #endif
}

/// The order as you've just dragged it, shown until the server has it too.
@MainActor @Observable
final class Arranging {
    private(set) var mine: [Item]?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var waiting = 0

    func move(_ list: Item, _ now: [Item], _ ids: [String], _ target: String, _ after: Bool) {
        guard let new = InPlace.moved(now, ids, target, after, id: \.id) else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { mine = new }
        // One after the other: every change is worked out from what the server has by then.
        let before = work
        waiting += 1
        work = Task {
            await before?.value
            let worked = await LibraryStore.shared.arrange(list, as: new, told: nil).value
            waiting -= 1
            if !worked { withAnimation(.smooth(duration: 0.3)) { mine = nil } }
        }
    }
    /// The server's answer is here.
    func arrived() { if waiting == 0 { mine = nil } }
}
