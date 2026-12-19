import AppKit

/// A double click on the edge of the sidebar brings back its usual width. The system would make it as wide as it may get.
@MainActor final class SidebarEdge {
    nonisolated static let usual: CGFloat = 200
    private var monitor: Any?
    private var glide: Task<Void, Never>?

    nonisolated init() {}

    func watch() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated { self?.takes(event) == true ? nil : event }
        }
    }

    private func takes(_ event: NSEvent) -> Bool {
        glide?.cancel()
        guard event.clickCount == 2, let window = event.window, window.toolbar != nil, let root = window.contentView, let split = Self.split(in: root), let side = split.arrangedSubviews.first, !split.isSubviewCollapsed(side) else { return false }
        let at = split.convert(event.locationInWindow, from: nil), edge = side.frame.maxX
        // Only where the pointer turns into the arrows, and not up in the title bar.
        guard abs(at.x - edge) <= 5, window.contentLayoutRect.contains(event.locationInWindow) else { return false }
        let from = side.frame.width
        guard abs(from - Self.usual) > 1 else { return true }
        if Platform.reduceMotion { split.setPosition(Self.usual, ofDividerAt: 0); return true }
        glide = Task {
            let start = CACurrentMediaTime(), length = 0.28
            while !Task.isCancelled {
                let t = min((CACurrentMediaTime() - start) / length, 1), eased = 1 - pow(1 - t, 3)
                split.setPosition(from + (Self.usual - from) * eased, ofDividerAt: 0)
                if t >= 1 { break }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
        return true
    }

    private static func split(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView, split.isVertical { return split }
        for child in view.subviews { if let found = split(in: child) { return found } }
        return nil
    }
}
