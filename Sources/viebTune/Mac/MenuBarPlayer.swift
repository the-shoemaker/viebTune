import AppKit
import SwiftUI

/// A small player in the menu bar, for those who switch it on. A click opens it, a right click has the most important things as a menu.
@MainActor @Observable
final class MenuBarPlayer: NSObject {
    static let shared = MenuBarPlayer()

    var isOn = UserDefaults.standard.bool(forKey: "menuBarPlayer") { didSet {
        guard isOn != oldValue else { return }
        UserDefaults.standard.set(isOn, forKey: "menuBarPlayer")
        update()
    } }
    var showsTitle = UserDefaults.standard.object(forKey: "menuBarTitle") as? Bool ?? true { didSet {
        guard showsTitle != oldValue else { return }
        UserDefaults.standard.set(showsTitle, forKey: "menuBarTitle")
        tell()
    } }
    /// While it's closed, nothing of it is there that could cost anything.
    fileprivate(set) var isOpen = false

    @ObservationIgnored private var item: NSStatusItem?
    @ObservationIgnored private var seen: NSKeyValueObservation?
    @ObservationIgnored private var panel: Panel?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var closed = Date.distantPast

    func update() {
        guard isOn else {
            close()
            seen = nil
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        guard item == nil else { return }
        let new = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        new.autosaveName = "player"
        // Pulled out of the menu bar with ⌘, it's switched off in the settings too.
        new.behavior = .removalAllowed
        new.isVisible = true
        seen = new.observe(\.isVisible, options: [.new]) { _, change in
            guard change.newValue == false else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { MenuBarPlayer.shared.isOn = false } }
        }
        if let button = new.button {
            button.image = Self.sign
            button.imagePosition = .imageLeading
            button.font = .menuBarFont(ofSize: 0)
            button.target = self
            button.action = #selector(pressed)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        item = new
        tell()
    }

    /// The song beside the sign, and again whenever it changes.
    private func tell() {
        guard let button = item?.button else { return }
        let song = withObservationTracking { Player.shared.track.map { ($0.title, $0.artistName) } } onChange: {
            DispatchQueue.main.async { MainActor.assumeIsolated { MenuBarPlayer.shared.tell() } }
        }
        var title = showsTitle ? song?.0 ?? "" : ""
        if title.count > 30 { title = title.prefix(29).trimmingCharacters(in: .whitespaces) + "…" }
        if !title.isEmpty { title = " " + title }
        if button.title != title { button.title = title }
        button.toolTip = song.map { "\($0.0)\n\($0.1)" } ?? AppInfo.name
        button.setAccessibilityLabel(song.map { "\(AppInfo.name), \($0.0), \($0.1)" } ?? AppInfo.name)
    }

    /// The record of the app's icon, in the colour of the menu bar.
    private static let sign: NSImage = {
        let image = NSImage(size: NSSize(width: 17, height: 17), flipped: true) { rect in
            let k = rect.width / 100, middle = NSPoint(x: 50 * k, y: 50 * k)
            let ring = NSBezierPath()
            ring.appendArc(withCenter: middle, radius: 47 * k, startAngle: -62, endAngle: 242, clockwise: false)
            ring.appendArc(withCenter: middle, radius: 13 * k, startAngle: 242, endAngle: -62, clockwise: true)
            ring.close()
            let play = NSBezierPath()
            play.move(to: NSPoint(x: 36 * k, y: 2 * k)); play.line(to: NSPoint(x: 64 * k, y: 2 * k)); play.line(to: NSPoint(x: 50 * k, y: 34 * k))
            play.close()
            NSColor.black.setFill()
            ring.fill(); play.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()

    @objc private func pressed() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true { close(); return showMenu() }
        // The same click has just closed it.
        guard Date.now.timeIntervalSince(closed) > 0.25 else { return }
        isOpen ? close() : open()
    }

    private func showMenu() {
        guard let item, let button = item.button else { return }
        let menu = NSMenu(), player = Player.shared
        func add(_ title: String, _ symbol: String, enabled: Bool = true, _ action: @escaping @MainActor () -> Void) {
            let entry = NSMenuItem(title: title, action: #selector(chosen(_:)), keyEquivalent: "")
            entry.target = self; entry.representedObject = Action(run: action); entry.isEnabled = enabled
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(entry)
        }
        menu.autoenablesItems = false
        let has = player.track != nil
        add(player.isPlaying ? say("Pause") : say("Play"), player.isPlaying ? "pause.fill" : "play.fill", enabled: has) { player.toggle() }
        add(say("Next"), "forward.fill", enabled: has) { player.next() }
        add(say("Previous"), "backward.fill", enabled: has) { player.previous() }
        menu.addItem(.separator())
        add(say("Open \(AppInfo.name)"), "macwindow") { Self.openApp() }
        add(say("Settings…"), "gearshape") { NSApp.activate(); SettingsWindow.show() }
        menu.addItem(.separator())
        add(say("Quit \(AppInfo.name)"), "power") { NSApp.terminate(nil) }
        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }
    private final class Action { let run: @MainActor () -> Void; init(run: @escaping @MainActor () -> Void) { self.run = run } }
    @objc private func chosen(_ sender: NSMenuItem) { (sender.representedObject as? Action)?.run() }

    /// The app's own window in front, then what's wanted there.
    static func openApp(_ then: @MainActor () -> Void = {}) {
        shared.close()
        NSApp.activate()
        SettingsWindow.openLibrary()
        then()
    }

    // MARK: Open and close

    func open() {
        guard let button = item?.button, let place = button.window?.convertToScreen(button.convert(button.bounds, to: nil)) else { return }
        let panel = panel ?? Panel()
        self.panel = panel
        let screen = button.window?.screen ?? NSScreen.main, room = screen?.visibleFrame ?? .zero
        // The window is higher than what's in it: that grows and shrinks inside, and clicks beside it go through to what's behind.
        let size = NSSize(width: MenuBarCard.width + MenuBarCard.shadow * 2, height: min(620, room.height))
        let x = min(max(place.midX - size.width / 2, room.minX + 8 - MenuBarCard.shadow), room.maxX - 8 + MenuBarCard.shadow - size.width)
        panel.setFrame(NSRect(x: x, y: min(place.minY, room.maxY) - size.height, width: size.width, height: size.height), display: true)
        isOpen = true
        panel.alphaValue = 1
        // Tests stay behind everything and leave the keyboard to whoever is typing.
        if AppInfo.isDemo { panel.orderBack(nil) } else { panel.makeKeyAndOrderFront(nil) }
        // After the click, the button would let go of its colour.
        DispatchQueue.main.async { [self] in if isOpen { button.highlight(true) } }
        watch()
    }

    func close() {
        guard isOpen else { return }
        monitors.forEach { NSEvent.removeMonitor($0) }; monitors = []
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        isOpen = false; closed = .now
        item?.button?.highlight(false)
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Platform.reduceMotion ? 0 : 0.16
            panel.animator().alphaValue = 0
        } completionHandler: { MainActor.assumeIsolated { if !MenuBarPlayer.shared.isOpen { panel.orderOut(nil) } } }
    }

    /// Anything done elsewhere closes it, as with the system's own.
    private func watch() {
        guard !AppInfo.isDemo else { return }
        if let one = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in MainActor.assumeIsolated { MenuBarPlayer.shared.close() } }) { monitors.append(one) }
        if let one = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { event in
            MainActor.assumeIsolated {
                let mine = MenuBarPlayer.shared
                // Its bubbles and menus are windows of their own that belong to it. The button in the menu bar decides for itself.
                var window = event.window
                while let one = window, one !== mine.panel { window = one.parent }
                if window == nil, let other = event.window, other !== mine.item?.button?.window, other.level.rawValue < NSWindow.Level.popUpMenu.rawValue { mine.close() }
            }
            return event
        }) { monitors.append(one) }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(leave), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(leave), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }
    @objc private func leave() { close() }

    #if DEV
    /// For pictures of it.
    var window: NSWindow? { panel }
    var button: NSStatusBarButton? { item?.button }
    #endif

    private final class Panel: NSPanel {
        init() {
            super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            level = AppInfo.isDemo ? .normal : .statusBar
            // It also opens while the app is hidden.
            canHide = false
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            isOpaque = false; backgroundColor = .clear; hasShadow = false
            isMovable = false; hidesOnDeactivate = false; isReleasedWhenClosed = false
            animationBehavior = .none
            let host = NSHostingView(rootView: MenuBarCard())
            host.sizingOptions = []
            contentView = host
        }
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { MenuBarPlayer.shared.close() }
        override func keyDown(with event: NSEvent) {
            switch event.keyCode {
            case 49: if !event.isARepeat { Player.shared.toggle() }
            case 53: MenuBarPlayer.shared.close()
            default: super.keyDown(with: event)
            }
        }
    }
}

/// What opens: the song on the colours of its cover, the controls, the volume and what comes next.
struct MenuBarCard: View {
    static let width: CGFloat = 330, shadow: CGFloat = 34
    private var menu: MenuBarPlayer { .shared }
    private var player: Player { .shared }

    var body: some View {
        VStack(spacing: 0) {
            if menu.isOpen {
                card
                    .overlay(alignment: .bottom) { Notice().padding(.bottom, -92).padding(.horizontal, 12) }
                    .transition(Platform.reduceMotion ? .identity : .asymmetric(insertion: .scale(scale: 0.95, anchor: .top).combined(with: .opacity), removal: .identity))
            }
            Spacer(minLength: 0)
        }
        // Gone only once the window has faded out.
        .animation(menu.isOpen ? .spring(response: 0.26, dampingFraction: 0.86) : .linear(duration: 0.01).delay(0.2), value: menu.isOpen)
        .padding(.horizontal, Self.shadow).padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Group { if player.track == nil { empty } else { playing } }
            .frame(width: Self.width)
            .background { ArtworkBackdrop(path: player.track?.thumb) }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.5) }
            .foregroundStyle(.white).tint(.white).environment(\.colorScheme, .dark)
            .compositingGroup()
            .shadow(color: .black.opacity(0.34), radius: 15, y: 8)
    }

    private var playing: some View {
        let next = Array(player.upcoming.prefix(3))
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { MenuBarPlayer.openApp { Navigator.shared.showStage(true) } } label: {
                    Melting(key: player.track?.thumb, isPicture: true) { Artwork(path: player.track?.thumb, pixels: 260, shape: .rounded(11)) }
                        .tellsWhySilent(radius: 11).frame(width: 92, height: 92)
                        .shadow(color: .black.opacity(0.28), radius: 9, y: 4)
                        .scaleEffect(player.isPlaying ? 1 : 0.94)
                        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: player.isPlaying)
                }
                .buttonStyle(.plain).help("Open the full player").accessibilityLabel("Open the full player")
                Melting(key: player.track?.id) { if let track = player.track {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 15, weight: .bold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Text(track.artistName).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                        if !track.albumName.isEmpty {
                            HStack(spacing: 4) { Text(track.albumName); YearLabel(track: track) }.font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                        }
                        Stars(item: track, size: 11).padding(.top, 5)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Scrubber(tint: .white, stacked: true).padding(.top, 16)
            Transport(scale: 1.1, spacing: 10, roomForSkips: 0).padding(.top, 2)
            HStack(spacing: 2) {
                Volume(tint: .white, width: 176).frame(maxWidth: .infinity, alignment: .leading)
                sleep
                more
            }
            .padding(.leading, -8).padding(.trailing, -7).padding(.top, 8)
            if !next.isEmpty {
                Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.top, 10).padding(.horizontal, -18)
                Text("Up Next").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.55)).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 11).padding(.bottom, 3)
                VStack(spacing: 0) { ForEach(next) { entry in Row(entry: entry).transition(.opacity) } }.padding(.horizontal, -8).padding(.bottom, -8)
            }
        }
        .padding(18)
        .animation(.smooth(duration: 0.35), value: next.map(\.id))
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "music.note").font(.system(size: 30, weight: .medium)).foregroundStyle(.white.opacity(0.7)).padding(.bottom, 6)
            Text("Not Playing").font(.system(size: 15, weight: .bold))
            Text("Pick something in the app, then it plays here too.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
            Button { MenuBarPlayer.openApp() } label: { Text("Open \(AppInfo.name)").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 16).padding(.vertical, 8).background(.white.opacity(0.16), in: .capsule).contentShape(.capsule) }
                .buttonStyle(.plain).padding(.top, 12)
        }
        .padding(26)
    }

    private var sleep: some View {
        let on = SleepTimer.shared.goal != nil
        return Menu { SleepMenu.Choices() } label: { sign(on ? "moon.zzz.fill" : "moon.zzz", strong: on) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(SleepTimer.shared.told ?? say("Sleep Timer")).accessibilityLabel("Sleep Timer")
    }

    private var more: some View {
        Menu {
            if let track = player.track { Button("Go to Album", systemImage: "square.stack") { MenuBarPlayer.openApp { Navigator.shared.open(track) } } }
            Button("Lyrics", systemImage: "quote.bubble") { MenuBarPlayer.openApp { Navigator.shared.showStage(true) } }
            Button("Queue", systemImage: "list.bullet") { MenuBarPlayer.openApp { if Navigator.shared.panel != .queue { Navigator.shared.toggleQueue() } } }
            Divider()
            Button("Open \(AppInfo.name)", systemImage: "macwindow") { MenuBarPlayer.openApp() }
            Button("Settings…", systemImage: "gearshape") { MenuBarPlayer.shared.close(); NSApp.activate(); SettingsWindow.show() }
            Button("Quit \(AppInfo.name)", systemImage: "power") { NSApp.terminate(nil) }
        } label: { sign("ellipsis", strong: false) }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("More").accessibilityLabel("More")
    }

    private func sign(_ symbol: String, strong: Bool) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(strong ? 1 : 0.75)).frame(width: 30, height: 30).contentShape(Circle())
    }

    private struct Row: View {
        let entry: Player.Entry
        @State private var hovering = false
        var body: some View {
            Button { Player.shared.jump(to: entry) } label: {
                HStack(spacing: 10) {
                    Artwork(path: entry.track.thumb, pixels: 80, shape: .rounded(5)).frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(entry.track.title).font(.system(size: 12.5, weight: .medium))
                        Text(entry.track.artistName).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill").font(.system(size: 10)).opacity(hovering ? 0.8 : 0)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(.white.opacity(hovering ? 0.12 : 0), in: .rect(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}
