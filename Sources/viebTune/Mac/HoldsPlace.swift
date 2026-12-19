import AppKit
import SwiftUI

extension View {
    /// What's in the middle of a scrolled page stays there while the layout changes: the sidebar or the queue opens, the window or the covers get another size.
    /// Goes around the page's content, inside its scroll view.
    func holdsPlace() -> some View { background { HoldsPlace().allowsHitTesting(false).accessibilityHidden(true) } }
}

/// Works on the scroll view itself, in the same moment it gets its new size: anything later would show as a jump.
private struct HoldsPlace: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        private weak var scroll: NSScrollView?
        private var watching: [NSObjectProtocol] = []
        /// What was in the middle: how far down the page, from 0 to 1.
        private var middle: CGFloat = 0, isAtTop = true
        private var width: CGFloat = 0, look = ""
        /// Until when changes of height come from a new layout, and not from something that was added.
        private var until = Date.distantPast
        private var isMoving = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            if window != nil { DispatchQueue.main.async { [weak self] in self?.start() } }
        }
        override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); resized() }
        deinit { watching.forEach(NotificationCenter.default.removeObserver) }

        private func stop() { watching.forEach(NotificationCenter.default.removeObserver); watching = []; scroll = nil }

        private func start() {
            guard scroll == nil, window != nil, let found = enclosingScrollView, let page = found.documentView else { return }
            scroll = found
            width = frame.width; look = Self.look
            found.contentView.postsBoundsChangedNotifications = true
            page.postsFrameChangedNotifications = true
            func on(_ name: Notification.Name, _ object: Any, _ run: @escaping @MainActor (Probe) -> Void) {
                watching.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in MainActor.assumeIsolated { if let self { run(self) } } })
            }
            on(NSView.boundsDidChangeNotification, found.contentView) { $0.scrolled() }
            on(NSView.frameDidChangeNotification, page) { $0.resized() }
            // Whoever scrolls decides.
            on(NSScrollView.willStartLiveScrollNotification, found) { $0.until = .distantPast }
            remember()
        }

        private static var look: String { "\(UserDefaults.standard.object(forKey: "coverWidth") ?? "") \(Navigator.shared.asList)" }

        private func remember() {
            guard let scroll, let page = scroll.documentView, page.frame.height > 0 else { return }
            let seen = scroll.contentView.bounds
            isAtTop = seen.minY < 30 - scroll.contentInsets.top
            middle = seen.midY / page.frame.height
        }

        private func notice() {
            guard scroll != nil else { return }
            // Not the scroll view's width: that goes on under the sidebar.
            let now = frame.width, how = Self.look
            guard abs(now - width) > 0.5 || how != look else { return }
            width = now; look = how
            until = Date().addingTimeInterval(0.6)
        }

        private func scrolled() {
            guard !isMoving else { return }
            notice()
            if Date() >= until { remember() }
        }

        private func resized() {
            notice()
            guard Date() < until, !isAtTop, !isMoving, let scroll, let page = scroll.documentView else { return }
            let seen = scroll.contentView.bounds, top = -scroll.contentInsets.top
            let lowest = max(page.frame.height - seen.height + scroll.contentInsets.bottom, top)
            let y = min(max(middle * page.frame.height - seen.height / 2, top), lowest)
            guard abs(y - seen.minY) > 0.5 else { return }
            isMoving = true
            scroll.contentView.setBoundsOrigin(NSPoint(x: seen.minX, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            isMoving = false
        }
    }
}
