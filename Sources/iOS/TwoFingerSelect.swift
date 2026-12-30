import SwiftUI

/// Two fingers across the songs of a list choose them, as in Apple's own lists: no Select needed first. Back again gives back what was chosen on the way,
/// and starting on a chosen song takes songs out. At the edge of the screen, the list scrolls along.
struct TwoFingerSelect: ViewModifier {
    /// Where the rows lie, top and bottom, by their song. Not watched by anything: it changes while scrolling.
    final class Places { var rows: [String: ClosedRange<CGFloat>] = [:] }
    static let space = "songs"

    let places: Places, list: UUID, playlist: Item?
    let all: () -> [SongSelection.Song]
    private var chosen: SongSelection { .shared }

    func body(content: Content) -> some View {
        content.coordinateSpace(.named(Self.space)).gesture(Fingers(began: { began(at: $0) }, moved: { moved(to: $0) }, ended: { withAnimation(.smooth(duration: 0.25)) { chosen.endSweep() } }))
    }

    /// The song there, or the closest one: between two discs there's a title.
    private func song(at y: CGFloat, in all: [SongSelection.Song]) -> String? {
        func away(_ row: ClosedRange<CGFloat>) -> CGFloat { max(row.lowerBound - y, y - row.upperBound, 0) }
        return all.compactMap { song in places.rows[song.id].map { (song.id, away($0)) } }.min { $0.1 < $1.1 }?.0
    }
    private func began(at y: CGFloat) -> Bool {
        let all = all()
        guard let id = song(at: y, in: all) else { return false }
        withAnimation(.smooth(duration: 0.25)) { chosen.beginSweep(id, in: list, of: all, playlist: playlist) }
        return true
    }
    private func moved(to y: CGFloat) { if let id = song(at: y, in: chosen.sweepable) { chosen.sweep(to: id) } }

    /// Tells a row's place, so that a finger finds it.
    struct Place: ViewModifier {
        let id: String, places: Places
        func body(content: Content) -> some View {
            content.onGeometryChange(for: ClosedRange<CGFloat>.self) { let frame = $0.frame(in: .named(TwoFingerSelect.space)); return frame.minY...max(frame.maxY, frame.minY) } action: { places.rows[id] = $0 }
        }
    }

    // MARK: The fingers

    private struct Fingers: UIGestureRecognizerRepresentable {
        let began: (CGFloat) -> Bool, moved: (CGFloat) -> Void, ended: () -> Void

        func makeCoordinator(converter: CoordinateSpaceConverter) -> Follower { Follower() }
        func makeUIGestureRecognizer(context: Context) -> TwoFingers { TwoFingers() }
        func handleUIGestureRecognizerAction(_ fingers: TwoFingers, context: Context) {
            let follower = context.coordinator
            switch fingers.state {
            case .began:
                let y = context.converter.location(in: .named(TwoFingerSelect.space)).y
                guard began(y) else { fingers.isEnabled = false; fingers.isEnabled = true; return }
                follower.start(fingers, at: y, moved: moved)
            case .changed: follower.look()
            case .ended, .cancelled, .failed: if follower.stop() { ended() }
            default: break
            }
        }
    }

    /// Begins as soon as two fingers move, a little before the page would scroll with them. With one finger it stays out of the way.
    final class TwoFingers: UIGestureRecognizer {
        private var down: [UITouch] = [], from = CGPoint.zero
        private func middle() -> CGPoint {
            let all = down.map { $0.location(in: nil) }
            return CGPoint(x: all.map(\.x).reduce(0, +) / CGFloat(max(all.count, 1)), y: all.map(\.y).reduce(0, +) / CGFloat(max(all.count, 1)))
        }
        override func location(in view: UIView?) -> CGPoint {
            guard !down.isEmpty else { return super.location(in: view) }
            let all = down.map { $0.location(in: view) }
            return CGPoint(x: all.map(\.x).reduce(0, +) / CGFloat(all.count), y: all.map(\.y).reduce(0, +) / CGFloat(all.count))
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if state != .possible { touches.forEach { ignore($0, for: event) }; return }
            down += touches
            if down.count > 2 { state = .failed } else { from = middle() }
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard state == .possible else { state = .changed; return }
            let to = middle(), way = hypot(to.x - from.x, to.y - from.y)
            // One finger alone scrolls or swipes.
            if down.count == 1 { if way > 10 { state = .failed } } else if way > 4 { state = .began }
        }
        // The last place counts: one finger always leaves first.
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = state == .possible ? .failed : .ended }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = state == .possible ? .failed : .cancelled }
        override func reset() { super.reset(); down = [] }
    }

    /// Follows the fingers over the list, also while it scrolls under them.
    @MainActor final class Follower: NSObject {
        private weak var fingers: TwoFingers?
        private weak var page: UIScrollView?
        /// From the page's content to the list. It stays the same however far the page is scrolled.
        private var top: CGFloat = 0
        private var moved: (CGFloat) -> Void = { _ in }
        private var link: CADisplayLink?
        private var last = 0.0

        func start(_ fingers: TwoFingers, at y: CGFloat, moved: @escaping (CGFloat) -> Void) {
            self.fingers = fingers; self.moved = moved
            var at = fingers.view?.window?.hitTest(fingers.location(in: nil), with: nil)
            while let view = at, !(view is UIScrollView && view.bounds.height < (view as! UIScrollView).contentSize.height + 1) { at = view.superview }
            page = at as? UIScrollView
            top = fingers.location(in: page).y - y
            last = CACurrentMediaTime()
            link?.invalidate()
            link = CADisplayLink(target: self, selector: #selector(scroll))
            link?.add(to: .main, forMode: .common)
        }
        func look() { if let fingers, link != nil { moved(fingers.location(in: page).y - top) } }
        /// Whether there was something to end.
        func stop() -> Bool { defer { link?.invalidate(); link = nil; moved = { _ in } }; return link != nil }

        /// Faster the closer to the edge.
        @objc private func scroll() {
            let now = CACurrentMediaTime(), passed = min(now - last, 0.05)
            last = now
            guard let fingers, let page else { return }
            let y = fingers.location(in: page).y - page.contentOffset.y, inset = page.adjustedContentInset, edge: CGFloat = 110
            let above = inset.top + edge - y, below = y - (page.bounds.height - inset.bottom - edge)
            let speed = above > 0 ? -min(above / edge, 1.4) : below > 0 ? min(below / edge, 1.4) : 0
            guard speed != 0 else { return }
            let new = min(max(page.contentOffset.y + speed * 620 * passed, -inset.top), max(page.contentSize.height + inset.bottom - page.bounds.height, -inset.top))
            guard abs(new - page.contentOffset.y) > 0.1 else { return }
            page.contentOffset.y = new
            look()
        }
    }
}
