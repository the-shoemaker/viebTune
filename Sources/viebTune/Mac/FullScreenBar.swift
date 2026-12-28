import AppKit

/// In full screen macOS moves the toolbar into a window of its own and paints the title bar's grey into it, a band across the top of the page.
/// In a window the bar is see-through and the page runs up under it. This makes full screen the same.
@MainActor final class FullScreenBar {
    private var watching: [Any] = []
    private var beforeDrawing: CFRunLoopObserver?
    /// The window on its way into full screen or there already.
    private weak var page: NSWindow?
    /// Asked before every picture, so each class is looked at only once.
    private var kinds: [ObjectIdentifier: Kind] = [:]
    private enum Kind { case background, material, buttons, other }

    nonisolated init() {}

    func watch() {
        let center = NotificationCenter.default
        watching = [
            center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: nil, queue: .main) { [weak self] note in let window = note.object as? NSWindow; MainActor.assumeIsolated { self?.page = window; self?.start() } },
            // The bar gets its grey on the way there, and macOS photographs the window for the flight right after. That's before the next drawing.
            center.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: nil) { [weak self] _ in MainActor.assumeIsolated { if self?.beforeDrawing != nil { self?.clear() } } },
            center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } },
        ]
    }

    /// macOS brings the grey back whenever the bar changes: the sidebar slides, a button comes or goes. Removed last thing before drawing, it's never seen.
    private func start() {
        guard beforeDrawing == nil else { return }
        // Drawing happens at these two points, at 2 000 000. The second one is for the loops macOS runs inside its own, as on the way into full screen.
        let new = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.beforeWaiting, .exit]).rawValue, true, 1_900_000) { [weak self] _, _ in MainActor.assumeIsolated { self?.clear() } }
        CFRunLoopAddObserver(CFRunLoopGetMain(), new, .commonModes)
        beforeDrawing = new
    }

    private func stop() {
        guard let old = beforeDrawing, !NSApp.windows.contains(where: { $0.styleMask.contains(.fullScreen) }) else { return }
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), old, .commonModes)
        beforeDrawing = nil; page = nil
    }

    private func clear() {
        // Only if the page really runs up under the bar. Otherwise there'd be nothing but black.
        guard let page, page.styleMask.contains(.fullSizeContentView), let content = page.contentView, content.frame.height >= page.frame.height - 1 else { return }
        for bar in NSApp.windows where Self.isBar(bar) {
            if bar.isOpaque { bar.isOpaque = false }
            if bar.backgroundColor != .clear { bar.backgroundColor = .clear }
            if let top = bar.contentView?.superview ?? bar.contentView { hide(in: top, across: bar.frame.width) }
        }
    }

    static func isBar(_ window: NSWindow) -> Bool { String(describing: type(of: window)).contains("ToolbarFullScreen") }

    private func hide(in view: NSView, across width: CGFloat) {
        for sub in view.subviews {
            switch kind(of: sub) {
            // With the sidebar open it comes in two pieces, one over it and one over the page.
            case .background: if !sub.isHidden { sub.isHidden = true }
            case .material where sub.frame.width >= width - 2: if !sub.isHidden { sub.isHidden = true }
            case .buttons: break
            default: hide(in: sub, across: width)
            }
        }
    }

    private func kind(of view: NSView) -> Kind {
        let id = ObjectIdentifier(type(of: view))
        if let known = kinds[id] { return known }
        let name = String(describing: type(of: view))
        let new: Kind = name.contains("TitlebarBackground") || name.contains("TitlebarSeparator") ? .background
            : view is NSVisualEffectView && !name.contains("Glass") || name.contains("Separator") ? .material
            : name.contains("NSToolbarView") ? .buttons : .other
        kinds[id] = new
        return new
    }
}
