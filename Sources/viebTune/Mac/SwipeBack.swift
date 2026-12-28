import AppKit
import SwiftUI

/// Two fingers to the right on a page further in goes back, as in Safari and GlassFin. An arrow comes in from the edge and the page dims
/// a little; past the point where letting go goes back, the trackpad ticks.
/// What moves sideways itself keeps the gesture: shelves, and songs (`ScrollStart` asks those first).
@MainActor @Observable
final class SwipeBack {
    static let shared = SwipeBack()
    /// 0 while nothing happens, 1 where letting go goes back, a little more past it.
    private(set) var progress: CGFloat = 0
    var isArmed: Bool { progress >= 1 }

    private static let distance: CGFloat = 150
    @ObservationIgnored private var tracking = false
    @ObservationIgnored private var swallowsMomentum = false
    @ObservationIgnored private var x: CGFloat = 0
    @ObservationIgnored private var last: CGFloat = 0

    private init() {}

    /// True: the event is ours and goes no further.
    func take(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas else { return false }
        if !event.momentumPhase.isEmpty { return swallowsMomentum }
        // Natural scrolling or not, this is the way the fingers go.
        let fingers = event.isDirectionInvertedFromDevice || AppInfo.isDemo ? event.scrollingDeltaX : -event.scrollingDeltaX
        if event.phase.contains(.began) {
            swallowsMomentum = false
            // The end of the last one never came: nothing stays half way.
            if tracking { tracking = false; rest() }
            guard fingers > 0, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.5, canGoBack(event) else { return false }
            tracking = true
            x = fingers; last = fingers
            move(to: x)
            return true
        }
        guard tracking else { return false }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            tracking = false
            swallowsMomentum = true
            // A quick flick counts too, short of the full way.
            let goes = !event.phase.contains(.cancelled) && (progress >= 1 || (progress > 0.35 && last > 6))
            if goes {
                Navigator.shared.back()
                withAnimation(.smooth(duration: 0.3)) { progress = 0 }
            } else { rest() }
            return true
        }
        x = max(0, x + fingers); last = fingers
        move(to: x)
        return true
    }

    private func rest() { withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { progress = 0 } }

    private func move(to x: CGFloat) {
        let new = x / Self.distance
        // Beyond the point, it gives less and less.
        let eased = new <= 1 ? new : 1 + (1 - 1 / (1 + (new - 1) * 0.6)) * 0.4
        if (eased >= 1) != (progress >= 1) { if eased >= 1 { Haptics.drop() } else { Haptics.tick() } }
        progress = eased
    }

    private func canGoBack(_ event: NSEvent) -> Bool {
        let nav = Navigator.shared
        guard NSEvent.isSwipeTrackingFromScrollEventsEnabled, !nav.path.isEmpty, !nav.stage,
              let window = event.window, window.attachedSheet == nil, window.identifier?.rawValue.hasPrefix("main") == true,
              let frame = window.contentView?.superview else { return false }
        let point = event.locationInWindow
        // The queue or the lyrics beside the page aren't the page.
        if nav.panel != .none, point.x > window.frame.width - SidePanelView.width { return false }
        guard let hit = frame.hitTest(point) else { return false }
        // Over a row that goes sideways, the fingers always mean the row, even at its start.
        return !sequence(first: hit, next: \.superview).contains { view in
            guard let clip = (view as? NSScrollView)?.contentView else { return false }
            // How far it could go, both ways. Comparing widths isn't enough: a shelf also has room to pass under the sidebar.
            let here = clip.bounds
            return clip.constrainBoundsRect(here.offsetBy(dx: 100_000, dy: 0)).minX - clip.constrainBoundsRect(here.offsetBy(dx: -100_000, dy: 0)).minX > 1
        }
    }
}

/// The page dims a little under the fingers. A view of its own, so that following them never touches the page.
struct SwipeBackShade: View {
    let isTop: Bool
    var body: some View {
        let progress = isTop ? min(SwipeBack.shared.progress, 1.3) : 0
        if progress > 0 { Color.black.opacity(progress * 0.14).ignoresSafeArea().allowsHitTesting(false) }
    }
}

/// The arrow at the left edge while two fingers take you back.
struct SwipeBackSign: View {
    private var swipe: SwipeBack { .shared }
    var body: some View {
        let progress = min(swipe.progress, 1.3), armed = swipe.isArmed
        Image(systemName: "chevron.left")
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(armed ? Color.black : Color.primary)
            .frame(width: 42, height: 42)
            .background { Circle().fill(.white).opacity(armed ? 1 : 0) }
            .glassEffect(.regular, in: .circle)
            .scaleEffect(0.7 + 0.3 * min(progress, 1) + (armed ? 0.06 : 0))
            .offset(x: -46 + 64 * progress)
            .opacity(Double(min(1, progress * 2.5)))
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: armed)
            .padding(.leading, 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
