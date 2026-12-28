#if DEV
import AppKit
import SwiftUI

/// Pictures of the settings window, and films of the sidebars.
extension DevTools {
    /// With the button in the title bar, as by hand.
    @MainActor private static func toggleSidebar(_ window: NSWindow) {
        guard let button = window.titlebarAccessoryViewControllers.lazy.compactMap({ $0.view.subviews.first as? NSButton }).first else { say("no sidebar button"); return }
        button.performClick(nil)
    }
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    @MainActor private static func picture(_ window: NSWindow) -> CGImage? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue()
    }
    nonisolated private static func write(_ image: CGImage, _ path: String) { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
    private static func say(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }

    @MainActor private static func scrollers(in view: NSView?) -> [NSScrollView] {
        guard let view else { return [] }
        return ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollers(in: $0) }
    }
    /// Scrolls the page beside the sidebar.
    @MainActor private static func scroll(_ window: NSWindow, by points: CGFloat) {
        guard let page = scrollers(in: window.contentView).filter({ !$0.isHiddenOrHasHiddenAncestor && $0.convert($0.bounds, to: nil).minX > 60 }).max(by: { $0.frame.width <= $1.frame.width }) else { say("nothing scrolls"); return }
        let most = max(0, (page.documentView?.frame.height ?? 0) - page.contentView.bounds.height + page.contentInsets.top + page.contentInsets.bottom) - page.contentInsets.top
        page.contentView.scroll(to: NSPoint(x: 0, y: max(-page.contentInsets.top, min(page.contentView.bounds.origin.y + points, most)))); page.reflectScrolledClipView(page.contentView)
    }

    /// settingstour:/folder:width:height : every page of the settings, at the top and scrolled, and the pages behind About.
    @MainActor static func settingsTour(_ folder: String, _ size: NSSize?) async {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        while LibraryStore.shared.albums == nil { try? await Task.sleep(for: .milliseconds(50)) }
        SettingsWindow.show("general")
        guard let window = SettingsWindow.window else { say("no window"); return }
        if let size { window.setContentSize(size) }
        var n = 0
        func shot(_ name: String, wait: Double = 0.7) async {
            try? await Task.sleep(for: .seconds(wait)); n += 1
            if let image = picture(window) { write(image, String(format: "%@/%02d-%@.png", folder, n, name)) }
        }
        for page in AppSettings.groups.flatMap({ $0 }).map(\.id) + PartAbout.pages + ["downloads/list"] {
            SettingsWindow.show(page); let name = page.replacingOccurrences(of: "/", with: "-"); await shot(name)
            scroll(window, by: 90); await shot(name + "-scrolled")
        }
        AppSettings.nav.text = "dark mode"; await shot("search"); AppSettings.nav.text = ""
        toggleSidebar(window); SettingsWindow.show("playback"); await shot("closed sidebar")
        SettingsWindow.show("about/privacy"); await shot("closed sidebar, privacy"); toggleSidebar(window)
        AppScreens.shared.show(.welcome); try? await Task.sleep(for: .seconds(1))
        if let welcome = NSApp.windows.first(where: { $0.isVisible && $0.frame.width == 480 }), let image = picture(welcome) { write(image, folder + "/99-welcome.png") } else { say("no welcome") }
        AppScreens.shared.screen = nil; try? await Task.sleep(for: .seconds(0.5))
        say("welcome gone: \(!NSApp.windows.contains { $0.isVisible && $0.frame.width == 480 })")
        say("size \(window.frame.size)")
    }

    /// slidefilm:/folder:main|settings:width:height : the sidebar closed and opened again, picture by picture.
    @MainActor static func slideFilm(_ folder: String, _ which: String, _ size: NSSize) async {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        while LibraryStore.shared.albums == nil { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .seconds(2))
        if which == "settings" { SettingsWindow.show("playback") }
        guard let window = which == "settings" ? SettingsWindow.window : NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) else { say("no window"); return }
        NSApp.activate(); window.makeKeyAndOrderFront(nil)
        window.setContentSize(size); try? await Task.sleep(for: .seconds(1.5))
        say("\(which) asked \(size), is \(window.contentLayoutRect.size) smallest \(window.contentMinSize) \(window.minSize)")
        for round in ["1close", "2open"] {
            var taken: [(Double, CGImage)] = []
            let start = ProcessInfo.processInfo.systemUptime
            if which == "settings" { toggleSidebar(window) } else { NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil) }
            while ProcessInfo.processInfo.systemUptime - start < 0.9 {
                if let image = picture(window) { taken.append((ProcessInfo.processInfo.systemUptime - start, image)) }
                try? await Task.sleep(for: .milliseconds(8))
            }
            for (i, one) in taken.enumerated() { write(one.1, String(format: "%@/%@-%02d-%03d.png", folder, round, i, Int(one.0 * 1000))) }
            say("\(round): \(taken.count) pictures")
            try? await Task.sleep(for: .seconds(0.8))
        }
    }
}
#endif
