#if DEV
import AppKit

/// The player in the menu bar, against a pretend server, with pictures of it.
///
///     VIEBTUNE_SERVER=http://127.0.0.1:32499 VIEBTUNE_SHOW=menubar:/some/folder viebTune
extension DevTools {
    /// Editing a shelf from its heading, picture by picture from the moment the sheet comes.
    @MainActor static func filmEditor(_ folder: String) async {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        try? await Task.sleep(for: .seconds(5))
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }) else { return }
        var shots: [(Int, CGImage)] = []
        let layout = HomeLayout.shared, began = CACurrentMediaTime()
        layout.edited = layout.shelves[1].id; layout.isEditing = true
        while CACurrentMediaTime() - began < 1.6 {
            if let sheet = window.attachedSheet, let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(sheet.windowNumber), 1)?.takeRetainedValue() { shots.append((Int((CACurrentMediaTime() - began) * 1000), image)) }
            try? await Task.sleep(for: .milliseconds(12))
        }
        for (ms, image) in shots { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + String(format: "/edit-%04d.png", ms))) }
        print("\(shots.count) pictures")
    }

    /// Dragging only works in the window you're in. Only when nobody has touched the Mac for two minutes.
    @MainActor static func comeForward(_ window: NSWindow) async {
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard idle > 120 else { print("  somebody is here, stays in the background"); return }
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); try? await Task.sleep(for: .milliseconds(500))
    }

    /// How long pictures take while something happens.
    @MainActor private final class Beat: NSObject {
        var last = 0.0, gaps: [Double] = []
        @objc func tick(_ link: CADisplayLink) { let now = CACurrentMediaTime(); if last > 0 { gaps.append((now - last) * 1000) }; last = now }
        var told: String { "longest " + gaps.sorted(by: >).prefix(3).map { "\(Int($0))" }.joined(separator: ", ") + " ms of \(gaps.count) pictures" }
        func start() { gaps = []; last = 0 }
    }

    /// The queue beside the pages: how smoothly it switches to the history, and how soon a song is gone after the click.
    @MainActor static func testPanel(_ folder: String) async {
        let player = Player.shared, nav = Navigator.shared, store = LibraryStore.shared
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        for _ in 0..<200 where store.albums?.isEmpty != false { await wait(0.1) }
        guard let client = store.client, let albums = store.albums, let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }), let view = window.contentView else { print("✗ no library"); return }
        var songs: [Item] = []
        for album in albums.prefix(8) { songs += (try? await client.tracks(ofAlbum: album.ratingKey)) ?? [] }
        player.play(Array(songs.prefix(40)), startingAt: 0, shuffled: false, title: "Many")
        for _ in 0..<12 { player.next(); await wait(0.15) }
        await wait(1)
        let beat = Beat(), link = view.displayLink(target: beat, selector: #selector(Beat.tick(_:)))
        link.add(to: .main, forMode: .common)
        beat.start(); nav.toggleQueue(); await wait(0.7); print("open:", beat.told)
        beat.start(); await wait(1.2); print("the other list comes:", beat.told)
        for round in 1...4 { beat.start(); nav.queueHistory.toggle(); await wait(0.6); print("switch \(round):", beat.told) }
        photograph(to: folder + "/queue.png")
        let x = window.frame.width - 22 - 26 - 2 - 13
        for y in stride(from: 150.0, to: 420, by: 52) {
            let before = player.queue.count, began = CACurrentMediaTime()
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: window.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
                await wait(0.03)
            }
            beat.start()
            while player.queue.count == before, CACurrentMediaTime() - began < 1.5 { await wait(0.004) }
            print("click at \(Int(y)):", player.queue.count == before ? "nothing" : "gone after \(Int((CACurrentMediaTime() - began) * 1000)) ms", beat.told)
            await wait(0.8)
        }
        photograph(to: folder + "/queue after.png")
        // Up and down with a song, as fast as a hand does it.
        let before = player.queue.map(\.id)
        func send(_ type: NSEvent.EventType, _ y: Double) {
            if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x - 160, y: window.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) }
        }
        await comeForward(window)
        send(.leftMouseDown, 200); await wait(0.05); beat.start()
        var slowest = 0.0
        for i in 0..<120 {
            let began = CACurrentMediaTime()
            send(.leftMouseDragged, 200 + 150 * sin(Double(i) / 120 * 2.4 * .pi)); slowest = max(slowest, CACurrentMediaTime() - began)
            if i == 45 { photograph(to: folder + "/queue lifted.png") }
            await wait(0.012)
        }
        print("sorting:", beat.told, "slowest step \(Int(slowest * 1000)) ms")
        send(.leftMouseUp, 200 + 150 * sin(2.4 * .pi)); await wait(0.6)
        print(player.queue.map(\.id) != before ? "✓" : "✗", "the song is somewhere else now"); photograph(to: folder + "/queue sorted.png")
    }

    /// How long until the lyrics begin to open, and whether their light still runs after another window was open.
    @MainActor static func testLyrics(_ folder: String) async {
        let player = Player.shared, nav = Navigator.shared, store = LibraryStore.shared, session = LyricsSession.shared
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        for _ in 0..<200 where store.albums?.isEmpty != false { await wait(0.1) }
        guard let client = store.client, let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }), let view = window.contentView else { print("✗ no library"); return }
        print("window", window.identifier?.rawValue ?? "-")
        for album in store.albums ?? [] where session.state != .found {
            guard let song = try? await client.tracks(ofAlbum: album.ratingKey).first else { continue }
            player.play([song], startingAt: 0, shuffled: false, title: "One")
            for _ in 0..<20 where session.state != .found { await wait(0.1) }
        }
        print("lyrics:", session.state, session.lyrics?.hasWordTiming == true ? "word by word" : "by line")
        let beat = Beat(), link = view.displayLink(target: beat, selector: #selector(Beat.tick(_:)))
        link.add(to: .main, forMode: .common)
        for beside in [false, true] {
            nav.moveLyrics(beside: beside); await wait(1); nav.toggleLyrics(); await wait(1)
            for round in 1...4 {
                let began = CACurrentMediaTime()
                beat.start(); beat.last = began
                nav.toggleLyrics()
                await wait(0.7); print(beside ? "beside" : "full", round, "first picture after \(Int(beat.gaps.first ?? -1)) ms,", beat.told)
                if round == 4 { photograph(to: folder + (beside ? "/lyrics beside.png" : "/lyrics full.png")) }
                beat.start(); beat.last = CACurrentMediaTime(); nav.toggleLyrics(); await wait(0.7); print("  closed:", beat.told)
            }
        }
        let state = LyricsWindowState.shared
        SettingsWindow.show("equalizer"); await wait(1); SettingsWindow.window?.close(); await wait(1)
        print(state.isVisible ? "✓" : "✗", "the light runs on after the settings were open")
        link.invalidate()
    }

    /// The info of the song that plays, and of one that doesn't.
    @MainActor static func testInfo(_ folder: String) async {
        let nav = Navigator.shared, store = LibraryStore.shared
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        for _ in 0..<200 where store.albums?.isEmpty != false { await wait(0.1) }
        guard let client = store.client, let album = store.albums?.first(where: { $0.title == "Glass Harbour" }), let songs = try? await client.tracks(ofAlbum: album.ratingKey), songs.count > 2 else { print("✗ no songs"); return }
        Player.shared.play(songs, startingAt: 0, shuffled: false, title: "x"); await wait(3)
        nav.showInfo(songs[0]); await wait(2); photograph(to: folder + "/info playing.png")
        nav.hideInfo(); await wait(0.6); print(nav.info == nil ? "✓" : "✗", "gone")
        nav.showInfo(songs[2]); await wait(2); photograph(to: folder + "/info other.png"); nav.hideInfo(); await wait(0.5)
        nav.showStage(true); await wait(1); nav.showInfo(songs[0]); await wait(1.5); photograph(to: folder + "/info stage.png")
        do { let facts = try await client.facts(songs[0]); print("files", facts.files.map { "\($0.server) \($0.codec ?? "-") \($0.sampleRate ?? 0) \($0.isPlayed)" }, facts.genres, facts.label ?? "-", facts.released ?? "-") } catch { print("✗", error) }
    }

    /// Where lists end: the sidebars and pages scrolled halfway, in a low window.
    @MainActor static func testEnds(_ folder: String) async {
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        for _ in 0..<200 where LibraryStore.shared.albums?.isEmpty != false { await wait(0.1) }
        await wait(1)
        func scroll(_ window: NSWindow, _ y: CGFloat) {
            func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
            for s in all(window.contentView!) where (s.documentView?.frame.height ?? 0) > s.contentView.bounds.height + 20 { s.contentView.scroll(to: NSPoint(x: s.contentView.bounds.minX, y: y - s.contentInsets.top)); s.reflectScrolledClipView(s.contentView) }
        }
        func picture(_ window: NSWindow, _ name: String) {
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let number = UInt32(exactly: window.windowNumber), let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, number, 1)?.takeRetainedValue() else { return }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/" + name + ".png"))
        }
        guard let main = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }) else { print("✗ no window"); return }
        main.setContentSize(NSSize(width: 1240, height: 560)); Navigator.shared.toggleQueue(); await wait(2); scroll(main, 90); await wait(0.8); picture(main, "ends main")
        HomeLayout.shared.isEditing = true; await wait(1.5)
        if let sheet = main.attachedSheet { scroll(sheet, 60); await wait(0.6); picture(sheet, "ends sheet") }
        HomeLayout.shared.isEditing = false; await wait(0.8)
        SettingsWindow.show("playback"); await wait(1.2)
        if let window = SettingsWindow.window { window.setContentSize(window.contentMinSize); await wait(0.6); scroll(window, 70); await wait(0.6); picture(window, "ends settings"); scroll(window, 0); await wait(0.6); picture(window, "ends settings top") }
        print("done")
    }

    /// The equalizer's page: a preset while it's off, one step back after the other, letting go with the key in putBackKey, and nothing that moves.
    @MainActor static func testEqualizer(_ folder: String) async {
        let eq = Equalizer.shared, flat = Equalizer.flat.bands
        func check(_ name: String, _ ok: Bool, _ got: String = "") { print(ok ? "✓" : "✗", name, ok ? "" : got); fflush(stdout) }
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        eq.reset(); eq.isOn = false
        await wait(2)
        SettingsWindow.show("equalizer"); await wait(1.5)
        guard let window = SettingsWindow.window, let content = window.contentView else { print("✗ no window"); return }
        func picture(_ name: String) {
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() else { return }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/" + name + ".png"))
        }
        picture("eq off")
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        // The menu behind the selector, with what can be chosen in it.
        let popups = all(content).compactMap { $0 as? NSPopUpButton }
        for popup in popups {
            popup.menu?.delegate?.menuNeedsUpdate?(popup.menu!); popup.menu?.update()
            let items = popup.menu?.items ?? []
            print("  menu:", items.map { ($0.isEnabled && $0.action != nil ? "" : "×") + $0.title }.joined(separator: ", "))
            if let i = items.firstIndex(where: { $0.title == "More Bass" }) {
                popup.menu?.performActionForItem(at: i); await wait(0.6)
                check("a preset can be chosen while it's off, and switches it on", eq.isOn && eq.current?.name == "More Bass", "\(eq.isOn) \(eq.current?.name ?? "-")")
            }
        }
        if popups.isEmpty { print("  no NSPopUpButton, classes:", Set(all(content).map { String(describing: type(of: $0)) }).sorted().joined(separator: ", ")) }
        eq.reset(); eq.isOn = false; window.undoManager?.removeAllActions(); await wait(0.5)
        // The dots, from where the page has them: the third and the seventh.
        let page = NSRect(x: 200, y: 0, width: content.bounds.width - 200, height: content.bounds.height)
        func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
            if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: content.bounds.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) }
        }
        let args = (UserDefaults.standard.string(forKey: "eqDots") ?? "").split(separator: ",").compactMap { Double($0) }
        guard args.count == 3 else { print("page", page, "say where the dots are: eqDots x3,x7,y"); picture("eq dots"); return }
        await comeForward(window); print("  key \(window.isKeyWindow), at the dot:", content.superview?.hitTest(NSPoint(x: args[0], y: content.bounds.height - args[2])).map { "\(type(of: $0))" } ?? "-")
        func drag(_ x: Double, by dy: Double, held: () async -> Void = {}) async {
            send(.leftMouseDown, x, args[2])
            for i in 1...6 { await wait(0.02); send(.leftMouseDragged, x, args[2] + dy * Double(i) / 6) }
            await wait(0.05); await held(); send(.leftMouseUp, x, args[2] + dy); await wait(0.5)
        }
        await drag(args[0], by: -50); let first = eq.bands
        check("a dot moves, and switches it on", eq.isOn && first != flat, "\(first)"); picture("eq moved")
        await drag(args[1], by: 40); let second = eq.bands
        check("another one", second != first)
        do {
            send(.leftMouseDown, args[1], args[2] + 40)
            for i in 1...6 { await wait(0.02); send(.leftMouseDragged, args[1], args[2] + 40 - 15 * Double(i)) }
            let held = eq.bands
            DragCancel.shared.pretendEscape(); await wait(0.1); picture("eq back 1"); await wait(0.05); picture("eq back 2")
            await wait(0.4); let back = eq.bands
            send(.leftMouseDragged, args[1], args[2] - 80); await wait(0.1)
            check("let go while dragging", held != second && back == second && eq.bands == second, "\(held) \(back) \(eq.bands)")
            send(.leftMouseUp, args[1], args[2] - 80); await wait(0.4)
            check("and nothing afterwards", eq.bands == second)
        }
        func press(_ selector: String) async { window.makeKeyAndOrderFront(nil); if !NSApp.sendAction(Selector((selector)), to: nil, from: nil) { selector == "undo:" ? window.undoManager?.undo() : window.undoManager?.redo(); print("  (\(selector) went straight to the window)") }; await wait(0.6) }
        await press("undo:"); check("one step back", eq.bands == first, "\(eq.bands)")
        await press("undo:"); check("and the one before, off again", eq.bands == flat && !eq.isOn, "\(eq.bands) \(eq.isOn)")
        await press("redo:"); check("forward", eq.bands == first && eq.isOn, "\(eq.bands)")
        await press("redo:"); check("and forward", eq.bands == second)
        SettingsWindow.show("general"); await wait(0.5)
        check("nothing to undo on another page", window.undoManager?.canUndo != true)
        eq.reset(); eq.isOn = false
    }

    @MainActor static func testMenuBar(_ folder: String) async {
        let menu = MenuBarPlayer.shared, player = Player.shared, store = LibraryStore.shared
        func check(_ name: String, _ ok: Bool, _ got: String = "") { print(ok ? "✓" : "✗", name, ok ? "" : got); fflush(stdout) }
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func press() { menu.button.flatMap { NSApp.sendAction($0.action!, to: $0.target, from: $0) } }
        func picture(_ name: String) {
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
            for (window, end) in [(menu.window, ""), (menu.button?.window, "-sign")] {
                guard let window, let number = UInt32(exactly: window.windowNumber), number > 0, let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, number, 1)?.takeRetainedValue() else { print("no picture", name + end); continue }
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/" + name + end + ".png"))
            }
        }
        for _ in 0..<200 where store.albums?.isEmpty != false { await wait(0.1) }
        guard let client = store.client, let albums = store.albums, !albums.isEmpty else { print("✗ no library"); return }
        check("off by default", UserDefaults.standard.object(forKey: "menuBarPlayer") == nil && menu.button == nil)
        menu.isOn = true
        await wait(0.5)
        check("there once it's switched on", menu.button?.window?.isVisible == true)
        press(); await wait(0.8)
        check("opens", menu.isOpen && menu.window?.isVisible == true, "open \(menu.isOpen), there \(menu.window != nil), seen \(menu.window?.isVisible == true)")
        if !menu.isOpen { menu.open(); await wait(0.8) }
        picture("empty")
        var songs: [Item] = []
        for _ in 0..<5 where songs.count < 3 { songs = (try? await client.tracks(ofAlbum: albums[0].ratingKey)) ?? []; await wait(0.3) }
        guard songs.count > 2 else { print("✗ no songs"); return }
        player.play(songs, startingAt: 0, shuffled: false, context: albums[0].ratingKey, title: "x")
        await wait(3)
        check("tells the song", menu.button?.title.contains(songs[0].title.prefix(10)) == true, menu.button?.title ?? "-"); picture("playing")
        if let place = menu.button?.window?.frame, let window = menu.window?.frame, let screen = NSScreen.main?.frame {
            print("  sign", place, "window", window, "screen", screen)
            check("under the sign, on the screen", window.minX >= -MenuBarCard.shadow && window.maxX <= screen.maxX + MenuBarCard.shadow && abs(window.maxY - place.minY) < 12)
        }
        let space = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: menu.window?.windowNumber ?? 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
        menu.window?.sendEvent(space); await wait(0.8)
        check("space pauses", !player.isPlaying)
        SleepTimer.shared.hasStopped(); await wait(1); picture("asleep")
        menu.window?.sendEvent(space); await wait(1)
        check("and plays on", player.isPlaying && SleepTimer.shared.stopped == nil)
        player.next(); await wait(1.5); picture("next")
        check("tells the next song", menu.button?.title.contains(songs[1].title.prefix(10)) == true, menu.button?.title ?? "-")
        player.jump(to: player.upcoming.last!); await wait(1.5); picture("last")
        menu.showsTitle = false; await wait(0.3); check("only the sign", menu.button?.title == ""); picture("sign"); menu.showsTitle = true
        press(); await wait(0.5)
        check("closes", !menu.isOpen && menu.window?.isVisible == false)
        press(); await wait(0.5)
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: menu.window?.windowNumber ?? 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        menu.window?.sendEvent(escape); await wait(0.5)
        check("escape closes", !menu.isOpen)
        // As fast as anybody clicks: it must never stay behind.
        for _ in 0..<7 { menu.isOpen ? menu.close() : menu.open(); await wait(0.06) }
        await wait(0.6); check("many clicks", menu.isOpen == (menu.window?.isVisible == true) && (!menu.isOpen || menu.window?.alphaValue == 1), "\(menu.isOpen) \(menu.window?.alphaValue ?? -1)")
        menu.isOn = false; await wait(0.5)
        check("gone when switched off", menu.button == nil && menu.window?.isVisible != true)
        UserDefaults.standard.removeObject(forKey: "menuBarPlayer")
    }
}
#endif
