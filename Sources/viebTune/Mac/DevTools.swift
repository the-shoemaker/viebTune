#if DEV
import AppKit
import CAudio
import Foundation
import SwiftUI
import WebKit

/// Command line checks for development (see README).
enum DevTools {
    /// Saves a picture of our own window, then the demo quits. Needs no screen recording permission.
    @MainActor static func photograph(to path: String, small: Bool = false) {
        guard let found = NSApp.windows.first(where: { $0.isVisible && ($0.frame.width > 900) != small && $0.frame.width > 300 }) else { print("no window"); return }
        let window = found.attachedSheet?.attachedSheet ?? found.attachedSheet ?? found
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        var image: CGImage?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue()
        }
        guard let image else { print("no picture"); return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        // An open popover is a window of its own: it goes next to the picture as name-pop.png.
        for pop in NSApp.windows where pop.isVisible && String(describing: type(of: pop)).contains("Popover") {
            if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
               let shot = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(pop.windowNumber), 1)?.takeRetainedValue() {
                try? NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-pop.png")))
            }
        }
    }

    /// How long it is from one picture to the next on the main thread.
    @MainActor final class Pace: NSObject {
        private var link: CADisplayLink?, last = 0.0, all: [Double] = []
        func start() { all = []; last = CACurrentMediaTime(); link = NSApp.windows.first { $0.isVisible && $0.frame.width > 500 }?.displayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common) }
        @objc private func tick() { let now = CACurrentMediaTime(); all.append((now - last) * 1000); last = now }
        func stop() -> String { link?.invalidate(); return "\(all.count) pictures, longest waits \(all.sorted(by: >).prefix(6).map { String(Int($0)) }.joined(separator: " ")) ms" }
    }

    /// With the demo server: VIEBTUNE_SHOW="album:200 play lyrics" opens pages for screenshots.
    @MainActor static func showDemo() {
        guard AppInfo.isDemo, let steps = AppInfo.env["VIEBTUNE_SHOW"] else { return }
        let nav = Navigator.shared
        for step in steps.split(separator: " ").map(String.init) {
            let parts = step.components(separatedBy: ":")
            switch parts[0] {
            case "artists": nav.section = .artists
            case "albums": nav.section = .albums
            case "genres": nav.section = .tags(.albumGenres)
            case "moods": nav.section = .tags(.albumMoods)
            case "history": nav.section = .history
            case "home": nav.section = .home
            case "homeinside": nav.section = .albums; nav.open(.home) // a page further in with long shelves
            case "requests": nav.openRequests()
            case "choosehome": Task { try? await Task.sleep(for: .seconds(Double(parts.count > 1 ? parts[1] : "") ?? 3)); nav.choose(.home) }
            case "collections": nav.section = .albumCollections
            case "collection": Task {
                for _ in 0..<60 where LibraryStore.shared.collections == nil { try? await Task.sleep(for: .milliseconds(100)) }
                if let first = LibraryStore.shared.collections?.first { nav.open(.collection(first)) }
            }
            case "homefilm": Task {
                try? await Task.sleep(for: .seconds(4)); nav.choose(.home)
                for i in 0...9 { photograph(to: "/tmp/hf\(i).png"); try? await Task.sleep(for: .milliseconds(20)) }
                exit(0)
            }
            case "jellyfin": nav.addsJellyfin = true
            case "folders": nav.section = .folder(id: nil, title: "Folders")
            case "folderpath": Task { // folders inside folders, so far in that the way here doesn't fit
                nav.section = .folder(id: nil, title: "Folders")
                try? await Task.sleep(for: .seconds(1))
                let first = ((try? await LibraryStore.shared.client?.folder("", parent: nil)) ?? []).last.flatMap(Route.init)
                guard case .folder(let id, _) = first else { return print("no folder") }
                for name in ["Music on the Big Disk", "Imported from Old Computer", "Electronic and Ambient", "Collections and Box Sets", "Live Recordings", "Summer 2019", "Second Evening"] {
                    nav.open(.folder(id: id, title: name)); try? await Task.sleep(for: .milliseconds(500))
                }
            }
            case "album": nav.open(.album(id: parts[1]))
            case "artist": nav.open(.artist(id: parts[1], name: ""))
            case "playlist": nav.section = .playlist(id: parts[1])
            case "search": nav.search = parts[1]
            case "indextest": Task.detached { print(SongIndex.timeLoading(URL(fileURLWithPath: parts[1]))); print(SongIndex.timeLoading(URL(fileURLWithPath: parts[1]))); exit(0) }
            case "mutelater": Task { try? await Task.sleep(for: .seconds(3)); Player.shared.toggleMute() }
            case "searchlater": Task { try? await Task.sleep(for: .seconds(6)); nav.search = parts[1] } // once the library is in, as people do
            case "lyrics": nav.moveLyrics(beside: true)
            case "queue": nav.panel = .queue
            case "flipqueue": Task { // opens and closes it twice, as the button does, then takes a picture
                    for _ in 0..<4 { try? await Task.sleep(for: .seconds(0.9)); nav.toggleQueue() }
                    try? await Task.sleep(for: .seconds(1.5)); photograph(to: parts[1], small: false); exit(0)
                }
            case "full": nav.moveLyrics(beside: false)
            case "film": Task {
                    // Six pictures of the stage opening (or shrinking with "film:beside").
                    try? await Task.sleep(for: .seconds(3))
                    nav.moveLyrics(beside: parts.contains("beside"))
                    for i in 0..<6 { photograph(to: "/tmp/film\(i).png"); try? await Task.sleep(for: .milliseconds(50)) }
                }
            case "stageloop": Task { @MainActor in // opens and closes the big player over and over, to look at with sample
                    try? await Task.sleep(for: .seconds(4))
                    for i in 0..<30 { nav.showStage(i % 2 == 0); try? await Task.sleep(for: .seconds(0.7)) }
                    exit(0)
                }
            case "coverfilm": Task { @MainActor in // coverfilm:/folder, the big player opening and closing: pictures, and how evenly they come without anybody taking any
                    let pace = Pace()
                    try? await Task.sleep(for: .seconds(4))
                    if parts.contains("paused") { Player.shared.pause() }
                    for round in 0..<3 {
                        for on in [true, false] {
                            pace.start(); nav.showStage(on); try? await Task.sleep(for: .seconds(1)); print(on ? "opens" : "closes", round, pace.stop())
                            try? await Task.sleep(for: .seconds(0.6))
                        }
                    }
                    for on in [true, false] {
                        nav.showStage(on)
                        for i in 0..<20 { photograph(to: "\(parts[1])/\(on ? "in" : "out")\(String(format: "%02d", i)).png"); try? await Task.sleep(for: .milliseconds(12)) }
                        try? await Task.sleep(for: .seconds(1.2))
                    }
                    exit(0)
                }
            case "coverhunt": Task { @MainActor in await huntCover(parts[1], rounds: parts.count > 2 ? Int(parts[2]) ?? 3 : 3, parts.count > 3 ? String(parts[3]) : ""); exit(0) } // coverhunt:/folder:rounds
            case "click": Task {
                    // Points from the top right corner, through the normal event path.
                    try? await Task.sleep(for: .seconds(2))
                    guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 500 }) else { return }
                    let at = NSPoint(x: window.frame.width - (Double(parts[1]) ?? 0), y: window.frame.height - (Double(parts[2]) ?? 0))
                    for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
                        if let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: true) }
                    }
                }
            case "eqtest": Task { // switches the equalizer while music plays and looks for jumps in the sound
                try? await Task.sleep(for: .seconds(5))
                final class Heard: @unchecked Sendable { var sum: Float = 0, count = 0, jump: Float = 0, last: Float = 0, peak: Float = 0; func reset() -> (Float, Float, Float) { defer { sum = 0; count = 0; jump = 0; peak = 0 }; return (10 * log10(sum / Float(max(count, 1))), jump, peak) } }
                let heard = Heard()
                Player.shared.audio.recordOutput { p, n in for i in 0..<n { heard.jump = max(heard.jump, abs(p[i] - heard.last)); heard.last = p[i]; heard.sum += p[i] * p[i]; heard.peak = max(heard.peak, abs(p[i])) }; heard.count += n }
                let eq = Equalizer.shared, before = (eq.isOn, eq.bands)
                eq.isOn = false; try? await Task.sleep(for: .seconds(1)); _ = heard.reset()
                try? await Task.sleep(for: .seconds(2)); print("off (dB, largest step, peak)", heard.reset())
                eq.bands = Equalizer.sounds[0].bands; eq.isOn = true; try? await Task.sleep(for: .seconds(2)); print("more bass", heard.reset())
                for _ in 0..<6 { eq.isOn.toggle(); try? await Task.sleep(for: .milliseconds(300)) }; print("switching", heard.reset())
                eq.bands = [Double](repeating: 12, count: 10); try? await Task.sleep(for: .seconds(2)); print("all up", heard.reset())
                (eq.isOn, eq.bands) = before; exit(0)
            }
            case "fadetest": Task { // your volume stays the same, the sound goes down, pauses, and comes back up to it
                let player = Player.shared, mine = player.volume
                @MainActor func look(_ what: String) { print(String(format: "%@: %@, volume %.2f, heard %.3f", what, player.isPlaying ? "playing" : "paused", player.volume, player.heard)) }
                try? await Task.sleep(for: .seconds(4)); look("before")
                player.fadeOut(); for i in 1...11 { try? await Task.sleep(for: .seconds(1)); look("out \(i)") }
                player.fadeIn(); for i in 1...11 { try? await Task.sleep(for: .seconds(1)); look("in \(i)") }
                player.fadeOut(); try? await Task.sleep(for: .seconds(3)); player.pause(); look("pressed pause halfway"); player.resume(); look("pressed play")
                player.fadeOut(); try? await Task.sleep(for: .seconds(3)); player.next(); try? await Task.sleep(for: .seconds(1)); look("next song halfway")
                print(player.volume == mine ? "✓ volume kept" : "✗ volume changed"); exit(0)
            }
            case "mutetest": Task {
                let player = Player.shared
                try? await Task.sleep(for: .seconds(4))
                for _ in 0..<2 { player.muted.toggle(); for _ in 0..<7 { try? await Task.sleep(for: .milliseconds(100)); print(String(format: "%@ bar %.2f heard %.3f", player.muted ? "muting" : "unmuting", player.volume * player.openness, player.heard)) } }
                player.muted = true; try? await Task.sleep(for: .milliseconds(200)); player.muted = false; try? await Task.sleep(for: .milliseconds(700)); print("turned around halfway:", player.volume * player.openness)
                player.muted = true; try? await Task.sleep(for: .milliseconds(700)); player.setVolume(0.3); try? await Task.sleep(for: .milliseconds(300)); print("dragged out of mute:", player.volume * player.openness)
                exit(0)
            }
            case "cpu": Task { try? await Task.sleep(for: .seconds(6)); print(String(format: "cpu %.0f %%", await cpuShare(over: 6))); exit(0) }
            case "scrolltest": Task { try? await Task.sleep(for: .seconds(4)); await testScrolling(pointer: parts.count > 1); exit(0) } // scrolltest:pointer with one lying on the rows
            case "karaoketest": Task { await testKaraoke(); exit(0) }
            case "swaptest": Task { await testSwap(); exit(0) }
            case "karaoke": Task { try? await Task.sleep(for: .seconds(1)); Karaoke.shared.turnOn() }
            case "mergetest": Task { await testMerging(); exit(0) }
            case "playliststour": Task { await tourPlaylists(String(parts[1])); exit(0) }
            case "folderdrags": Task { await dragFolders(String(parts[1]), parts.dropFirst(2).map { $0.split(separator: ",").compactMap { Double($0) } }); exit(0) }
            case "playliststest": Task { await testPlaylists(); exit(0) }
            case "transfertour": Task { await tourTransfer(String(parts[1])); exit(0) }
            case "transfertest": Task { await testTransfer(); exit(0) }
            case "sync": Task { await testSync(parts.dropFirst().joined(separator: ":")); exit(0) }
            case "siritest": Task { await testSiri(); exit(0) }
            case "widgettour": Task { await tourWidgets(parts[1]); exit(0) } // widgettour:/folder
            case "speakerstest": Task { await testSpeakers(); exit(0) }
            // An export from another server: importtest:/file.zip
            case "importtest": Task { await testImport(String(parts[1])); exit(0) }
            case "featurestest": Task { await testFeatures(); exit(0) }
            case "editfilm": Task { await filmEditor(parts[1]); exit(0) }
            case "info": Task { await testInfo(parts[1]); exit(0) }
            case "eqpage": Task { await testEqualizer(parts[1]); exit(0) }
            case "openlyrics": Task { await testLyrics(parts[1]); exit(0) }
            case "filters": Task { await testFilters(parts[1]); exit(0) }
            case "ends": Task { await testEnds(parts[1]); exit(0) }
            case "panel": Task { await testPanel(parts[1]); exit(0) }
            case "menubar": Task { await testMenuBar(parts[1]); exit(0) }
            case "keystest": Task { @MainActor in // the keys for searching and for the sidebar, without coming to the front. keystest:folder
                try? await Task.sleep(for: .seconds(4))
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }) else { note("no window"); exit(1) }
                @MainActor func key(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) async {
                    // What a real keyboard sends, whatever its layout.
                    guard let raw = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { return }
                    raw.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
                    guard let e = NSEvent(cgEvent: raw) else { return }
                    let took = window.performKeyEquivalent(with: e) ? "window" : NSApp.mainMenu?.performKeyEquivalent(with: e) == true ? "menu" : "nobody"
                    try? await Task.sleep(for: .milliseconds(900))
                    let editor = window.firstResponder as? NSTextView, field = editor?.delegate as? NSTextField
                    note("\(flags.contains(.shift) ? "shift " : flags.contains(.option) ? "option " : "")\(text): \(took), section \(String(describing: nav.section ?? .home).prefix(40)), path \(nav.path.count), stage \(nav.stage), cursor in \(field.map { $0 is NSSearchField ? "the search for everything" : "“\($0.placeholderString ?? "")”" } ?? "nothing"), playing \(Player.shared.track?.title ?? "-") \(Player.shared.isPlaying)")
                }
                for menu in NSApp.mainMenu?.items ?? [] { for item in menu.submenu?.items ?? [] where item.keyEquivalent.lowercased() == "f" { note("\(menu.title) > \(item.title): \(item.keyEquivalent) \(item.keyEquivalentModifierMask.rawValue >> 17)") } }
                note("numbered: " + SidebarLayout.shared.numbered.map(\.title).joined(separator: ", "))
                await key("2", 19); await key("4", 21); await key("f", 3); await key("F", 3, [.command, .shift])
                nav.section = .home; nav.open(.album(id: "200")); try? await Task.sleep(for: .seconds(1)); await key("f", 3); await key("F", 3, [.command, .shift]); photograph(to: parts[1] + "/after-shift.png"); await key("f", 3); photograph(to: parts[1] + "/again.png")
                window.makeFirstResponder(nil); await key("f", 3, [.command, .option]); await key("f", 3)
                window.makeFirstResponder(nil); nav.showStage(true); try? await Task.sleep(for: .seconds(1)); await key("F", 3, [.command, .shift])
                window.makeFirstResponder(nil); withAnimation { nav.columns = .detailOnly }; try? await Task.sleep(for: .seconds(1)); await key("F", 3, [.command, .shift])
                window.makeFirstResponder(nil); nav.section = .home; await key("1", 18)
                SidebarLayout.shared.toggle(.library); SidebarLayout.shared.toggle(.browse); try? await Task.sleep(for: .seconds(2))
                if let i = SidebarLayout.shared.numbered.firstIndex(where: { $0.song != nil }) { note("Go: " + (NSApp.mainMenu?.items.first { $0.title == "Go" }?.submenu?.items.map { "\($0.title) \($0.keyEquivalent)" }.joined(separator: ", ") ?? "")); await key("\(i + 1)", [18, 19, 20, 21, 23, 22, 26, 28, 25][i]); photograph(to: parts[1] + "/song.png") } else { note("no song among them") }
                SidebarLayout.shared.toggle(.library); SidebarLayout.shared.toggle(.browse)
                exit(0)
            }
            case "picktest": Task { @MainActor in // clicks rows: picktest:x:y of the first:picture:row height. The views are told to take clicks in the background too, so nobody's screen is taken over
                try? await Task.sleep(for: .seconds(3))
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }) else { exit(1) }
                let height = parts.count > 4 ? Double(parts[4]) ?? 40 : 40
                if AppInfo.env["VIEBTUNE_FRONT"] != nil { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); try? await Task.sleep(for: .milliseconds(500)) }
                @MainActor func click(_ row: Double, _ keys: NSEvent.ModifierFlags = [], times: Int = 1) async {
                    var view = window.contentView?.superview?.hitTest(NSPoint(x: Double(parts[1])!, y: window.frame.height - Double(parts[2])! - row * height))
                    let yes: @convention(block) (NSView, NSEvent?) -> Bool = { _, _ in true }
                    while let one = view { class_replaceMethod(type(of: one), #selector(NSView.acceptsFirstMouse(for:)), imp_implementationWithBlock(yes), "c@:@"); view = one.superview }
                    for n in 1...times { for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: Double(parts[1])!, y: window.frame.height - Double(parts[2])! - row * height), modifierFlags: keys, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) }
                        try? await Task.sleep(for: .milliseconds(40))
                    } }
                    try? await Task.sleep(for: .milliseconds(500))
                }
                @MainActor func tell(_ what: String) { print(what, SongSelection.shared.songs.compactMap(\.index), "playing", Player.shared.track?.index ?? 0) }
                photograph(to: parts[3] + ".none.png"); await click(1); tell("click 2:"); photograph(to: parts[3] + ".one.png"); await click(4, .shift); tell("shift 5:"); await click(2, .command); tell("command 3:"); await click(6, .command); tell("command 7:")
                photograph(to: parts[3])
                await click(3); tell("click 4:"); await click(5, times: 2); tell("double 6:")
                // After Select in the menu
                if let list = SongSelection.shared.list, let all = try? await LibraryStore.shared.client?.tracks(ofAlbum: "200") {
                    let playing = Player.shared.track?.index
                    SongSelection.shared.begin(all[1].id, in: list, of: all.map { .init(id: $0.id, item: $0) }, playlist: nil); try? await Task.sleep(for: .milliseconds(500)); tell("select 2:")
                    photograph(to: parts[3] + ".begin.png")
                    await click(3); tell("click 4:"); await click(5, .shift); tell("shift 6:"); await click(3); tell("click 4 again:"); await click(0, times: 2); tell("double 1, nothing new plays \(Player.shared.track?.index == playing):")
                    photograph(to: parts[3] + ".select.png")
                    let songs = all.map { SongSelection.Song(id: $0.id, item: $0) }
                    SongSelection.shared.begin(songs[0].id, in: list, of: songs, playlist: nil)
                    await click(5, .shift); tell("1, ⇧6 (1 to 6):"); await click(2); await click(4, .shift); tell("3 out, ⇧5 (1, 2, 6):"); try? await Task.sleep(for: .milliseconds(600)); photograph(to: parts[3] + ".out.png")
                    await click(3, .shift); tell("⇧4 (1, 2, 4, 5, 6):"); await click(1, .shift); tell("⇧2 (1, 5, 6):"); await click(0); await click(5, .shift); tell("1 out, ⇧6 (nothing):"); print("over: \(SongSelection.shared.list == nil)")
                    // Into it with ⇧ and out of it with Escape, picture by picture
                    await click(1)
                    for (name, run) in [("in", { SongSelection.shared.click(songs[4].id, in: list, of: songs, playlist: nil, keys: .shift) }), ("out", { SongSelection.shared.clear() })] as [(String, () -> Void)] {
                        run()
                        for n in 1...8 { try? await Task.sleep(for: .milliseconds(25)); photograph(to: parts[3] + ".\(name)\(n).png") }
                        try? await Task.sleep(for: .milliseconds(600)); tell("\(name), choosing \(SongSelection.shared.isOn):")
                    }
                }
                exit(0)
            }
            case "chosen": Task { try? await Task.sleep(for: .seconds(4)); await choose() }
            case "liststest": Task { await testLists(); exit(0) }
            case "toggletest": Task { await testToggling(); exit(0) }
            case "tour": Task { await tour(parts[1]); exit(0) }
            case "settingstour": Task { await settingsTour(parts[1], parts.count > 3 ? NSSize(width: Double(parts[2]) ?? 810, height: Double(parts[3]) ?? 600) : nil); exit(0) }
            case "slidefilm": Task { await slideFilm(parts[1], parts[2], NSSize(width: Double(parts[3]) ?? 900, height: Double(parts[4]) ?? 600)); exit(0) }
            case "reporttest": Task { await testReports(); exit(0) }
            case "menu": // clicks (from the top left) and tells where the menu opens
                Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { _ in MainActor.assumeIsolated {
                    guard let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }), let x = Double(parts[1]), let y = Double(parts[2]) else { return }
                    let timer = Timer(timeInterval: 1.2, repeats: false) { _ in MainActor.assumeIsolated {
                        for info in (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]) ?? [] where (info[kCGWindowOwnerPID as String] as? Int32) == getpid() {
                            guard let b = info[kCGWindowBounds as String] as? [String: CGFloat], let number = info[kCGWindowNumber as String] as? Int, number != window.windowNumber else { continue }
                            print("menu at", b["X"]! - window.frame.minX, b["Y"]! - (NSScreen.screens[0].frame.height - window.frame.maxY), "size", b["Width"]!, b["Height"]!)
                        }
                        if parts.count > 3 { photograph(to: parts[3], small: true) }
                        exit(0)
                    } }
                    RunLoop.main.add(timer, forMode: .common)
                    for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] { if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: window.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: true) } }
                } }
            case "toasts": Task { @MainActor in // where notices are beside and without the queue, and what the menus of an album say: toasts:/folder
                let store = LibraryStore.shared, dir = parts[1]
                while store.albums == nil || store.playlists == nil || store.collections == nil { try? await Task.sleep(for: .milliseconds(100)) }
                let album = store.albums![0], list = store.playlists!.first { !$0.smart }!
                let songs = (try? await store.tracks(for: album)) ?? []
                store.put(songs, in: list); store.createCollection("Rainy Days", with: album)
                try? await Task.sleep(for: .seconds(3))
                store.put([(try? await store.tracks(for: store.albums![1]))?.first].compactMap { $0 }, in: list)
                try? await Task.sleep(for: .seconds(3))
                Player.shared.play(songs)
                for (name, change) in [("page", {}), ("queue", { nav.panel = .queue }), ("stage", { nav.showStage(true) }), ("wide", { nav.panel = .none })] as [(String, () -> Void)] {
                    change(); store.notice = nil
                    try? await Task.sleep(for: .seconds(1.5))
                    if name == "page" { store.add(songs, to: list) } else { store.add(album, toCollection: store.collections!.first { $0.title == "Rainy Days" }!) }
                    try? await Task.sleep(for: .seconds(1.5))
                    print(name, store.notice ?? "-"); photograph(to: dir + "/toast-" + name + ".png")
                }
                for item in [album, store.albums![1], songs[0]] {
                    let menu = NSHostingMenu(rootView: ItemMenu(item: item)); menu.update()
                    for part in menu.items where part.title.hasPrefix("Add to P") || part.title.hasPrefix("Add to C") { part.submenu?.update(); print(item.title, "|", part.title, part.submenu?.items.map { "\($0.title)=\($0.state.rawValue)" } ?? []) }
                }
                exit(0)
            }
            case "cardfilm": Task { @MainActor in // the cover of a pinned album flies to its page and back, picture by picture: cardfilm:/folder:x:y
                let store = LibraryStore.shared, pins = SidebarLayout.shared
                while store.albums == nil { try? await Task.sleep(for: .milliseconds(50)) }
                for album in (store.albums ?? []).prefix(5) { pins.pin(album, true) }
                HomeLayout.shared.showPins(); nav.section = .home
                try? await Task.sleep(for: .seconds(3))
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }), parts.count > 3, let x = Double(parts[2]), let y = Double(parts[3]) else { exit(1) }
                var n = 0
                @MainActor func film(_ count: Int) async { for _ in 0..<count { n += 1; photograph(to: "\(parts[1])/\(String(format: "%02d", n)).png"); try? await Task.sleep(for: .milliseconds(12)) } }
                await film(1)
                for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] { if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: window.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: true) } }
                await film(12); try? await Task.sleep(for: .seconds(1.5)); await film(1)
                print("opened", nav.path.count); if nav.path.count > 0 { nav.back() }
                await film(16); try? await Task.sleep(for: .seconds(1)); await film(1)
                for album in (store.albums ?? []).prefix(5) { pins.pin(album, false) }
                exit(0)
            }
            case "fly": Task { // clicks a cover (points from the top left), films the way there and back, and compares the page before and after
                try? await Task.sleep(for: .seconds(3))
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }) else { return }
                func places() -> [CGFloat] { func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }; return all(window.contentView!).map(\.contentView.bounds.minX) }
                let before = places()
                photograph(to: "/tmp/fly0.png")
                func click(_ x: Double, _ y: Double) {
                    for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] { if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: window.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: true) } }
                }
                click(Double(parts[1]) ?? 0, Double(parts[2]) ?? 0)
                for i in 1...6 { try? await Task.sleep(for: .milliseconds(i == 1 ? 90 : 35)); photograph(to: "/tmp/fly\(i).png") }
                print("opened", nav.path.count)
                try? await Task.sleep(for: .seconds(1.5))
                photograph(to: "/tmp/fly7.png")
                guard nav.path.count > 0 else { exit(0) }
                nav.back()
                for i in 8...12 { try? await Task.sleep(for: .milliseconds(45)); photograph(to: "/tmp/fly\(i).png") }
                try? await Task.sleep(for: .seconds(1))
                photograph(to: "/tmp/fly13.png")
                print("sideways before", before, "after", places())
                exit(0)
            }
            case "takeoff": Task { // the second cover leaves with its play button
                try? await Task.sleep(for: .seconds(3))
                guard let album = LibraryStore.shared.albums?.first else { exit(1) }
                let spot = UUID()
                CoverFlight.shared.place(spot, CGRect(x: 385, y: 130, width: 119, height: 119))
                nav.open(album, from: spot, radius: 10, badge: .corner)
                for i in 0...13 { print(i, CoverFlight.shared.flight.map { String(format: "%.2f", $0.badgeStrength) } ?? "landed"); photograph(to: "/tmp/fly\(i).png"); try? await Task.sleep(for: .milliseconds(15)) }
                exit(0)
            }
            case "wheel": Task { // turns the mouse wheel at a point (from the top left), in the sheet if there is one
                try? await Task.sleep(for: .seconds(5))
                guard let main = NSApp.windows.first(where: { $0.toolbar != nil && $0.isVisible }) else { exit(1) }
                let window = main.attachedSheet ?? main
                photograph(to: "/tmp/wheel0.png")
                func offsets() -> [Int] { func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }; return all(window.contentView!).map { Int($0.contentView.bounds.minY) } }
                let point = NSPoint(x: Double(parts[1]) ?? 0, y: window.frame.height - (Double(parts[2]) ?? 0)), hit = window.contentView?.superview?.hitTest(point)
                print("over", hit.map { String(describing: type(of: $0)) } ?? "nothing", offsets())
                for _ in 0..<(parts.count > 3 ? Int(parts[3]) ?? 10 : 10) { if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -80, wheel2: 0, wheel3: 0), let event = NSEvent(cgEvent: cg) { hit?.scrollWheel(with: event) }; try? await Task.sleep(for: .milliseconds(30)) }
                try? await Task.sleep(for: .seconds(1)); print("after", offsets())
                if let sheet = main.attachedSheet, let view = sheet.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp/wheel1.png")) } else { photograph(to: "/tmp/wheel1.png") }
                exit(0)
            }
            case "padtest": Task { @MainActor in // two-finger scrolling the way a trackpad reports it
                try? await Task.sleep(for: .seconds(Double(parts.count > 1 ? parts[1] : "") ?? 6))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                if parts.count > 2 { window.setContentSize(NSSize(width: 1000, height: 400)); try? await Task.sleep(for: .seconds(1)) }
                func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
                let views = all(window.contentView!).filter { $0.frame.width > 500 && ($0.documentView?.frame.height ?? 0) > $0.contentSize.height + 12 }
                print("scroll views", views.map { "\(Int($0.frame.width))×\(Int($0.frame.height)) of \(Int($0.documentView?.frame.height ?? 0))" })
                guard let view = views.last else { exit(1) }
                let middle = window.convertPoint(toScreen: NSPoint(x: window.frame.width * 0.6, y: window.frame.height * 0.45))
                var first = true
                @MainActor func send(_ dx: Double, _ dy: Double, phase: Int64, momentum: Int64 = 0) async {
                    guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return }
                    cg.location = CGPoint(x: middle.x, y: NSScreen.screens[0].frame.height - middle.y)
                    cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase); cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
                    for field in [51, 91, 92] { if let f = CGEventField(rawValue: UInt32(field)) { cg.setIntegerValueField(f, value: Int64(window.windowNumber)) } }
                    typealias Aim = @convention(c) (CGEvent, CGPoint) -> Void
                    if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") { unsafeBitCast(symbol, to: Aim.self)(cg, CGPoint(x: window.frame.width * 0.6, y: window.frame.height * 0.55)) }
                    guard let event = NSEvent(cgEvent: cg) else { return }
                    if first { first = false
                        for one in all(window.contentView!) { print("  scroll view", one.convert(one.bounds, to: nil), "content", one.documentView?.frame.size ?? .zero, one === window.contentView?.superview?.hitTest(event.locationInWindow)?.enclosingScrollView ? "← under the pointer" : "") }
                        print("hit", window.contentView?.superview?.hitTest(event.locationInWindow).map { v in sequence(first: v, next: { $0.superview }).prefix(7).map { String(describing: type(of: $0)).prefix(40) }.joined(separator: " < ") } ?? "-"); print("event in window", event.window === window, event.locationInWindow, "phase", event.phase.rawValue, "precise", event.hasPreciseScrollingDeltas) }
                    NSApp.postEvent(event, atStart: false)
                    try? await Task.sleep(for: .milliseconds(9))
                }
                @MainActor func push(_ name: String, dx: Double, dy: Double, momentum: Bool = true, startFlat: Bool = false, jitter: Double = 0) async {
                    let before = view.contentView.bounds.minY
                    await send(0, 0, phase: 128); await send(jitter != 0 ? jitter : startFlat ? dx * 2 : dx, startFlat || jitter != 0 ? 0 : dy, phase: 1)
                    for i in 0..<14 { await send(startFlat && i < 2 ? dx * 2 : dx, startFlat && i < 2 ? 0 : dy, phase: 2) }
                    await send(0, 0, phase: 4)
                    if momentum { await send(0, dy, phase: 0, momentum: 1); for i in 0..<12 { await send(0, dy * (1 - Double(i) / 12), phase: 0, momentum: 2) }; await send(0, 0, phase: 0, momentum: 3) }
                    print(name.padding(toLength: 30, withPad: " ", startingAt: 0), "moved", Int(view.contentView.bounds.minY - before), nav.stage ? "following \(LyricsSession.shared.following) row \(LyricsSession.shared.activeRow)" : ""); try? await Task.sleep(for: .milliseconds(120))
                }
                for round in 1...3 {
                    print("round", round)
                    await push("straight down", dx: 0, dy: -8); await push("straight up", dx: 0, dy: 8)
                    await push("slightly aslant down", dx: 3, dy: -8); await push("slightly aslant up", dx: -3, dy: 8)
                    await push("starting sideways, then down", dx: 2, dy: -8, startFlat: true); await push("then up", dx: 0, dy: 8)
                    await push("one pixel sideways first", dx: 0, dy: -8, jitter: 1); await push("the same up", dx: 0, dy: 8, jitter: -1)
                    await push("two pixels sideways first", dx: 1, dy: -6, jitter: 2); await push("the same up", dx: -1, dy: 6, jitter: -2)
                    if round == 1 { // a row halfway, then let go
                        let queue = Player.shared.queue.count
                        await send(0, 0, phase: 128); await send(6, 0, phase: 1); for _ in 0..<14 { await send(6, 1, phase: 2) }; try? await Task.sleep(for: .milliseconds(400)); photograph(to: "/tmp/sw1.png")
                        await send(0, 0, phase: 4); try? await Task.sleep(for: .milliseconds(700)); print("queue", queue, "→", Player.shared.queue.count)
                        await send(0, 0, phase: 128); await send(-6, 0, phase: 1); for _ in 0..<14 { await send(-6, 0, phase: 2) }; try? await Task.sleep(for: .milliseconds(400)); photograph(to: "/tmp/sw2.png")
                        for _ in 0..<13 { await send(6, 0, phase: 2) }; await send(0, 0, phase: 4); try? await Task.sleep(for: .milliseconds(500)); photograph(to: "/tmp/sw3.png")
                    }
                    await push("sideways only", dx: 10, dy: 0); await push("down right after", dx: 0, dy: -8); await push("up", dx: 0, dy: 8)
                    print("   all", all(window.contentView!).map { Int($0.contentView.bounds.minY) })
                    await push("without momentum down", dx: 0, dy: -8, momentum: false); await push("without momentum up", dx: 0, dy: 8, momentum: false)
                }
                exit(0)
            }
            case "backtest": Task { @MainActor in // two fingers to the right, at points given as x,y (from the top left): backtest:x,y:x,y…
                try? await Task.sleep(for: .seconds(6))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                print("window", window.identifier?.rawValue ?? "-", "main", window === NSApp.mainWindow, "size", window.frame.size, "allowed by the system", NSEvent.isSwipeTrackingFromScrollEventsEnabled)
                @MainActor func send(_ at: CGPoint, _ dx: Double, _ dy: Double, phase: Int64, momentum: Int64 = 0) async {
                    guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return }
                    let screen = window.convertPoint(toScreen: NSPoint(x: at.x, y: window.frame.height - at.y))
                    cg.location = CGPoint(x: screen.x, y: NSScreen.screens[0].frame.height - screen.y)
                    cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase); cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
                    for field in [51, 91, 92] { if let f = CGEventField(rawValue: UInt32(field)) { cg.setIntegerValueField(f, value: Int64(window.windowNumber)) } }
                    typealias Aim = @convention(c) (CGEvent, CGPoint) -> Void
                    if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") { unsafeBitCast(symbol, to: Aim.self)(cg, at) }
                    guard let event = NSEvent(cgEvent: cg) else { return }
                    NSApp.postEvent(event, atStart: false)
                    try? await Task.sleep(for: .milliseconds(9))
                }
                /// dx per event, how many, and how it ends (4 lifted, 8 cancelled).
                @MainActor func swipe(_ name: String, _ at: CGPoint, dx: Double, dy: Double = 0, count: Int, tail: Double? = nil, end: Int64 = 4, picture: String? = nil) async {
                    let depth = nav.path.count, queue = Player.shared.queue.count
                    // What's under the fingers: every scroll view, with where it is.
                    let under = sequence(first: window.contentView?.superview?.hitTest(NSPoint(x: at.x, y: window.frame.height - at.y)), next: { $0?.superview }).prefix { $0 != nil }.compactMap { $0 as? NSScrollView }
                        .map { "\(Int($0.contentView.bounds.minX)),\(Int($0.contentView.bounds.minY)) of \(Int($0.documentView?.frame.width ?? 0))×\(Int($0.documentView?.frame.height ?? 0))" }
                    await send(at, 0, 0, phase: 128); await send(at, dx, dy, phase: 1)
                    for _ in 0..<count { await send(at, dx, dy, phase: 2) }
                    if let tail { for _ in 0..<6 { await send(at, tail, 0, phase: 2) } }
                    try? await Task.sleep(for: .milliseconds(60))
                    let most = SwipeBack.shared.progress
                    if let picture { try? await Task.sleep(for: .milliseconds(350)); photograph(to: picture) }
                    await send(at, 0, 0, phase: end)
                    await send(at, dx, dy, phase: 0, momentum: 1); for i in 0..<10 { await send(at, dx * (1 - Double(i) / 10), dy * (1 - Double(i) / 10), phase: 0, momentum: 2) }; await send(at, 0, 0, phase: 0, momentum: 3)
                    try? await Task.sleep(for: .milliseconds(700))
                    print(name.padding(toLength: 34, withPad: " ", startingAt: 0), "progress", String(format: "%.2f", most), "pages", depth, "→", nav.path.count, "queue", queue, "→", Player.shared.queue.count, "left over", SwipeBack.shared.progress, window.isMainWindow ? "" : "(in the background)", "under", under)
                }
                let route = nav.path.last
                @MainActor func again() async { if nav.path.isEmpty, let route { nav.open(route); try? await Task.sleep(for: .milliseconds(900)) } }
                for (i, text) in parts.dropFirst().enumerated() {
                    let xy = text.split(separator: ",").compactMap { Double($0) }; guard xy.count == 2 else { continue }
                    let at = CGPoint(x: xy[0], y: xy[1]); print("at", text)
                    await swipe(" slow, a little", at, dx: 3, count: 14, picture: "/tmp/back\(i)a.png"); await again()
                    await swipe(" far, then back again", at, dx: 10, count: 18, tail: -30); await again()
                    await swipe(" cancelled", at, dx: 10, count: 20, end: 8); await again()
                    await swipe(" to the left", at, dx: -10, count: 20); await again()
                    await swipe(" down", at, dx: 1, dy: -8, count: 20); await swipe(" up again", at, dx: 0, dy: 8, count: 40)
                    await swipe(" quick flick", at, dx: 14, count: 5); await again()
                    await swipe(" all the way", at, dx: 10, count: 20, picture: "/tmp/back\(i)b.png"); await again()
                    // The way back, once more as pictures.
                    if i == 0 { await send(at, 0, 0, phase: 128); for n in 0..<18 { await send(at, 10, 0, phase: n == 0 ? 1 : 2) }; await send(at, 0, 0, phase: 4); for n in 0..<16 { photograph(to: "/tmp/backf\(n).png"); try? await Task.sleep(for: .milliseconds(25)) }; await again() }
                }
                exit(0)
            }
            case "lyricwheel": Task { // scrolls the lyrics while a new line is gliding into place, and while nothing moves
                let session = LyricsSession.shared
                func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                window.setFrameOrigin(NSPoint(x: 100, y: 100))
                for (name, wait, delta) in [("during the glide, ahead", 120, Int32(-24)), ("during the glide, back", 120, 24), ("between lines, ahead", 1800, -24), ("between lines, a little back", 1800, 12)] {
                    session.resync(); try? await Task.sleep(for: .seconds(1.5))
                    let row = session.activeRow
                    for _ in 0..<1200 where session.activeRow == row { try? await Task.sleep(for: .milliseconds(10)) }
                    try? await Task.sleep(for: .milliseconds(wait))
                    guard let view = all(window.contentView!).first(where: { $0.frame.width > 500 && ($0.documentView?.frame.height ?? 0) > 1200 }) else { print("no lyrics", all(window.contentView!).map(\.frame)); exit(1) }
                    var seen = [Int(view.contentView.bounds.minY)]
                    for i in 0..<40 {
                        if i < 20, let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0) {
                            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                            let middle = window.convertPoint(toScreen: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil))
                            cg.location = CGPoint(x: middle.x, y: NSScreen.screens[0].frame.height - middle.y)
                            if let event = NSEvent(cgEvent: cg) { LyricsWheel.pretend?(event); view.scrollWheel(with: event) }
                        }
                        try? await Task.sleep(for: .milliseconds(16))
                        if i % 4 == 3 { seen.append(Int(view.contentView.bounds.minY)) }
                    }
                    let end = seen.last!; try? await Task.sleep(for: .seconds(5))
                    print(name, seen, "moved", end - seen[0], "of", Int(-delta) * 20, "| following", session.following, "| 5 s later", Int(view.contentView.bounds.minY))
                }
                exit(0)
            }
            case "dividertest": Task { // what a double click on the edge of the sidebar does
                try? await Task.sleep(for: .seconds(5))
                func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }), let split = all(window.contentView!.superview!).compactMap({ $0 as? NSSplitView }).first else { exit(1) }
                func width() -> Int { Int(split.arrangedSubviews[0].frame.width) }
                print("sidebar at first", width())
                for start in [300.0, 240, 195] {
                    split.setPosition(start, ofDividerAt: 0); try? await Task.sleep(for: .seconds(0.6)); let before = width()
                    let at = split.convert(NSPoint(x: split.arrangedSubviews[0].frame.maxX + split.dividerThickness / 2, y: split.bounds.midY), to: nil)
                    for click in 1...2 { for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: click, pressure: 1) { NSApp.postEvent(e, atStart: false) }
                    }; try? await Task.sleep(for: .milliseconds(60)) }
                    try? await Task.sleep(for: .seconds(1)); print("from", before, "double click →", width(), "hit", window.contentView?.superview?.hitTest(at).map { String(describing: Swift.type(of: $0)) } ?? "-")
                }
                exit(0)
            }
            case "esctest": Task { @MainActor in // with -reading YES: Esc closes the sheet
                try? await Task.sleep(for: .seconds(6))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                print("sheet", window.attachedSheet != nil)
                if let sheet = window.attachedSheet, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) { NSApp.postEvent(e, atStart: false) }
                try? await Task.sleep(for: .seconds(1.2)); print("after Esc: sheet", window.attachedSheet != nil); exit(0)
            }
            case "stagetap": Task { @MainActor in // the buttons in the title bar above the big lyrics
                try? await Task.sleep(for: .seconds(5))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                @MainActor func click(_ name: String, _ fromRight: Double) async {
                    let at = NSPoint(x: window.frame.width - fromRight, y: window.frame.height - 26)
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) } }
                    try? await Task.sleep(for: .seconds(1)); print(name, "→ stage", nav.stage, "panel", nav.panel, "history", nav.queueHistory)
                }
                nav.toggleQueue(); try? await Task.sleep(for: .seconds(1)); print("open: stage", nav.stage, "panel", nav.panel)
                await click("History tab", 225); await click("close queue", 20); nav.toggleQueue(); try? await Task.sleep(for: .seconds(1))
                await click("close lyrics beside the queue", 366); nav.showStage(true); try? await Task.sleep(for: .seconds(1)); await click("close queue again", 20); await click("close lyrics", 20)
                exit(0)
            }
            case "lookfilm": Task { // lyrics to the other side, or to another size: lookfilm:side / lookfilm:1.6
                try? await Task.sleep(for: .seconds(6))
                let settings = LyricsSettings.shared, what = String(parts.last ?? "side"), before = (settings.alignment, settings.scale)
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: Capture.self)
                if let size = Double(what) { settings.scale = size } else { settings.alignment = settings.alignment == .center ? .leading : .center }
                var taken: [CGImage] = []
                for _ in 0..<36 { if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() { taken.append(image) }; try? await Task.sleep(for: .milliseconds(15)) }
                (settings.alignment, settings.scale) = before
                for (i, image) in taken.enumerated() { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(format: "/tmp/lf/%02d.png", i))) }
                exit(0)
            }
            case "linefilm": Task { // lyrics from one line to the next: linefilm:seconds
                let at = Double(parts.last ?? "") ?? 8, player = Player.shared
                for _ in 0..<3000 where player.position < at { try? await Task.sleep(for: .milliseconds(10)) }
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: Capture.self)
                var taken: [CGImage] = []
                for _ in 0..<32 { if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() { taken.append(image) }; try? await Task.sleep(for: .milliseconds(25)) }
                print("to", player.position)
                for (i, image) in taken.enumerated() { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(format: "/tmp/lf/%02d.png", i))) }
                exit(0)
            }
            case "mutefilm": Task { @MainActor in // how long the bar is, picture by picture
                try? await Task.sleep(for: .seconds(5))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: Capture.self)
                for round in ["mute", "unmute", "halfway"] {
                    var taken: [(Double, CGImage)] = []; let start = ProcessInfo.processInfo.systemUptime
                    Player.shared.toggleMute(); var turned = false
                    while ProcessInfo.processInfo.systemUptime - start < 0.4 {
                        let now = ProcessInfo.processInfo.systemUptime - start
                        if round == "halfway", !turned, now > 0.07 { turned = true; Player.shared.toggleMute() }
                        if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() { taken.append((now, image)) }
                        try? await Task.sleep(for: .milliseconds(4))
                    }
                    for (i, one) in taken.enumerated() { try? NSBitmapImageRep(cgImage: one.1).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(format: "/tmp/mf/%@-%02d-%03d.png", round, i, Int(one.0 * 1000)))) }
                    try? await Task.sleep(for: .seconds(0.6))
                }
                exit(0)
            }
            case "resizefilm": Task { // the window made narrower and wider again, as by its edge, picture by picture
                try? await Task.sleep(for: .seconds(6))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: Capture.self)
                var taken: [(String, CGImage)] = []
                let full = window.frame
                for round in ["a", "b"] {
                    for i in 0..<26 {
                        let x = min(Double(i) / 19, 1), part = round == "a" ? x : 1 - x
                        var frame = full; frame.size.width -= 460 * part
                        window.setFrame(frame, display: true)
                        try? await Task.sleep(for: .milliseconds(16))
                        if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() { taken.append((String(format: "%@%02d", round, i), image)) }
                    }
                    try? await Task.sleep(for: .seconds(0.6))
                }
                window.setFrame(full, display: true)
                for (name, image) in taken { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp/qf/\(name).png")) }
                exit(0)
            }
            case "queuefilm": Task { // the top right corner while the queue opens and closes beside the big lyrics
                try? await Task.sleep(for: .seconds(6))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: Capture.self)
                var taken: [(String, CGImage)] = []
                for round in ["a", "b"] {
                    nav.toggleQueue()
                    for i in 0..<26 { if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() { taken.append((String(format: "%@%02d", round, i), image)) }; try? await Task.sleep(for: .milliseconds(12)) }
                    try? await Task.sleep(for: .seconds(1))
                }
                for (name, image) in taken { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp/qf/\(name).png")) }
                exit(0)
            }
            case "toolsfilm": Task { @MainActor in // the buttons at the top right on their way between the side and the big player. toolsfilm:/folder
                try? await Task.sleep(for: .seconds(5))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: Capture.self)
                let ways: [(String, () -> Void)] = [("a-side", { nav.moveLyrics(beside: true) }), ("b-full", { nav.moveLyrics(beside: false) }), ("c-side", { nav.moveLyrics(beside: true) }), ("d-queue", { nav.toggleQueue() }), ("e-stage", { nav.showStage(true) }), ("f-closequeue", { nav.toggleQueue() }), ("g-queue", { nav.toggleQueue() }), ("h-page", { nav.showStage(false) }), ("i-close", { nav.toggleQueue() })]
                for (name, way) in ways {
                    var taken: [CGImage] = []
                    way()
                    for _ in 0..<24 { if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() { taken.append(image) }; try? await Task.sleep(for: .milliseconds(14)) }
                    try? await Task.sleep(for: .seconds(1.2))
                    if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() { taken.append(image) }
                    for (i, image) in taken.enumerated() {
                        let scale = CGFloat(image.width) / window.frame.width
                        guard let part = image.cropping(to: CGRect(x: CGFloat(image.width) - 480 * scale, y: 0, width: 480 * scale, height: 60 * scale)) else { continue }
                        try? NSBitmapImageRep(cgImage: part).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(parts[1])/\(name)-\(String(format: "%02d", i)).png"))
                    }
                }
                exit(0)
            }
            case "nextfilm": Task {
                try? await Task.sleep(for: .seconds(5)); Player.shared.next()
                for i in 0...9 { photograph(to: "/tmp/nx\(i).png"); try? await Task.sleep(for: .milliseconds(20)) }
                exit(0)
            }
            case "active": Task { try? await Task.sleep(for: .seconds(1.5)); NSApp.activate(ignoringOtherApps: true); NSApp.windows.first { $0.toolbar != nil }?.makeKeyAndOrderFront(nil) }
            case "scrolled": Task { // everything moved down a little
                try? await Task.sleep(for: .seconds(2.5))
                func all(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
                for scroll in NSApp.windows.compactMap(\.contentView).flatMap(all) where (scroll.documentView?.frame.height ?? 0) > scroll.contentSize.height + 20 { scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX, y: scroll.contentView.bounds.minY + (Double(parts.last ?? "") ?? 60))); scroll.reflectScrolledClipView(scroll.contentView) }
            }
            case "aside": Task { // rows scrolled a little, so covers lie under the sidebar
                try? await Task.sleep(for: .seconds(2.5))
                func all(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
                for scroll in NSApp.windows.compactMap(\.contentView).flatMap(all) where (scroll.documentView?.frame.width ?? 0) > scroll.contentSize.width + 20 { scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX + 110, y: scroll.contentView.bounds.minY)); scroll.reflectScrolledClipView(scroll.contentView) }
            }
            case "hovertest": Task { // moves a pretended pointer from the page onto the sidebar and back
                try? await Task.sleep(for: .seconds(5))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                let place: @convention(block) (NSWindow) -> NSPoint = { w in SidebarMaterial.pretended.map { w.convertPoint(fromScreen: $0) } ?? .zero }
                for type in [NSWindow.self, Swift.type(of: window)] { class_replaceMethod(type, #selector(getter: NSWindow.mouseLocationOutsideOfEventStream), imp_implementationWithBlock(place), "{CGPoint=dd}@:") }
                let anywhere: @convention(block) (AnyObject) -> NSPoint = { _ in SidebarMaterial.pretended ?? .zero }
                class_replaceMethod(object_getClass(NSEvent.self), #selector(getter: NSEvent.mouseLocation), imp_implementationWithBlock(anywhere), "{CGPoint=dd}@:")
                for x in stride(from: 300.0, through: 100, by: -20) + [140.0, 180, 240, 300] {
                    for y in [160.0, 162] {
                        let at = NSPoint(x: x, y: window.frame.height - y)
                        SidebarMaterial.pretended = window.convertPoint(toScreen: at)
                        if let e = NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
                            func every(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(every) }
                            for view in (window.contentView?.superview).map(every) ?? [] { for area in view.trackingAreas where area.options.contains(.mouseMoved) {
                                if let into = NSEvent.enterExitEvent(with: .mouseEntered, location: at, modifierFlags: [], timestamp: e.timestamp, windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) { (area.owner as? NSResponder)?.mouseEntered(with: into) }
                                (area.owner as? NSResponder)?.mouseMoved(with: e)
                            } }
                            if let c = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: SidebarMaterial.pretended!.x, y: NSScreen.screens[0].frame.height - SidebarMaterial.pretended!.y), mouseButton: .left) { c.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber)); c.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber)); c.postToPid(getpid()) }
                        }
                        try? await Task.sleep(for: .milliseconds(120))
                    }
                    print("pointer at", Int(x), "sidebar:", SidebarMaterial.isUnderPointer)
                }
                exit(0)
            }
            case "list": nav.asList = true
            case "pins": Task { // a few of each kind in the sidebar, only for this run
                for _ in 0..<100 where LibraryStore.shared.collections == nil || LibraryStore.shared.albums == nil { try? await Task.sleep(for: .milliseconds(50)) }
                let store = LibraryStore.shared, layout = SidebarLayout.shared
                for old in layout.pins { layout.pin(old, false) }
                for song in (try? await store.client?.tracks(ofAlbum: "200")) ?? [] where (song.index ?? 9) < 3 { layout.pin(song, true) }
                for new in [store.albums?.first { $0.ratingKey.hasSuffix("201") }, store.artists?.first { $0.ratingKey.hasSuffix("105") }, store.collections?.first].compactMap({ $0 }) { layout.pin(new, true) }
            }
            case "fill", "edit", "choosing": Task { // the dialogs of a playlist
                for _ in 0..<100 where LibraryStore.shared.playlists == nil { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: .seconds(1))
                guard let list = LibraryStore.shared.playlists?.first(where: { !$0.smart }) else { return }
                nav.playlistSheet = parts[0] == "fill" ? .fill(list) : parts[0] == "edit" ? .edit(list) : .choose((try? await LibraryStore.shared.tracks(for: list)) ?? [])
            }
            case "grid": nav.asList = false
            case "settings" where parts.count > 1: AppSettings.nav.open(String(parts[1])); fallthrough
            case "settings": Task { try? await Task.sleep(for: .seconds(1)); NSApp.activate(); for item in NSApp.mainMenu?.items.first?.submenu?.items ?? [] where item.keyEquivalent == "," { _ = item.target?.perform(item.action, with: item) } }
            case "findtest": Task { try? await Task.sleep(for: .seconds(4)); note(AppSettings.ranking(String(parts[1]))); exit(0) }
            case "findall": Task { // with "settings": opens everything the search in the settings knows
                try? await Task.sleep(for: .seconds(5)); note(await AppSettings.openAll(parts.count > 1 ? String(parts[1]) : nil)); exit(0)
            }
            case "findshot": Task { @MainActor in // with "settings": types, opens the n-th thing found (none with -1), and takes a picture. findshot:text:n:seconds:path
                try? await Task.sleep(for: .seconds(4)); let search = AppSettings.nav
                search.text = parts[1].replacingOccurrences(of: "_", with: " "); try? await Task.sleep(for: .seconds(0.6))
                if let n = Int(parts[2]), search.hits.indices.contains(n) { search.open(search.hits[n].entry) }
                try? await Task.sleep(for: .seconds(Double(parts[3]) ?? 0.7)); photograph(to: String(parts[4]), small: true); exit(0)
            }
            case "findway": Task { @MainActor in // with "settings": types, opens the n-th thing found, and tells where the page is at every moment. findway:text:n
                try? await Task.sleep(for: .seconds(4)); let search = AppSettings.nav
                search.text = parts[1].replacingOccurrences(of: "_", with: " "); try? await Task.sleep(for: .seconds(0.6))
                guard let n = Int(parts[2]), search.hits.indices.contains(n), let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width < 900 && $0.frame.width > 400 }) else { note("not found"); exit(1) }
                func lists(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(lists) }
                let begin = ProcessInfo.processInfo.systemUptime; var last = ""
                // Right after each picture: Core Animation draws at 2000000.
                CFRunLoopAddObserver(CFRunLoopGetMain(), CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { _, _ in MainActor.assumeIsolated {
                    let from = window.attachedSheet?.contentView ?? window.contentView, found = from.map(lists)?.filter { $0.frame.width > 300 } ?? []
                    let now = found.map { "\(Int($0.contentView.bounds.minY)) of \(Int($0.documentView?.frame.height ?? 0)) in \(Int($0.contentView.bounds.height))" }.joined(separator: " | ") + (window.attachedSheet == nil ? "" : " sheet") + " lit \(search.lit ?? "-")"
                    if now != last { note(String(format: "%.3f ", ProcessInfo.processInfo.systemUptime - begin) + now); last = now }
                } }, .commonModes)
                search.open(search.hits[n].entry)
                try? await Task.sleep(for: .seconds(3)); exit(0)
            }
            case "songway": Task { @MainActor in // goes to the album of its n-th song, then of its m-th while it's open, and tells where the page is at every moment. songway:n:m:picture:width:height
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }), let songs = try? await LibraryStore.shared.client?.tracks(ofAlbum: "200"), let n = Int(parts[1]), let m = Int(parts[2]) else { note("not found"); exit(1) }
                if parts.count > 5 { window.setContentSize(NSSize(width: Double(parts[4])!, height: Double(parts[5])!)) }
                try? await Task.sleep(for: .seconds(3))
                func lists(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(lists) }
                var begin = ProcessInfo.processInfo.systemUptime, last = ""
                CFRunLoopAddObserver(CFRunLoopGetMain(), CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { _, _ in MainActor.assumeIsolated {
                    let found = window.contentView.map(lists)?.filter { $0.frame.width > 500 && $0.frame.height > 300 && !$0.isHiddenOrHasHiddenAncestor } ?? []
                    let now = found.map { "\(Int($0.contentView.bounds.minY)) of \(Int($0.documentView?.frame.height ?? 0))" }.joined(separator: " | ") + " lit \(SongAim.shared.lit ?? "-")"
                    if now != last { note(String(format: "%.3f ", ProcessInfo.processInfo.systemUptime - begin) + now); last = now }
                } }, .commonModes)
                for (name, i) in [("first", n), ("second", m)] {
                    begin = ProcessInfo.processInfo.systemUptime; note("== \(name): \(songs[i - 1].title)"); nav.open(songs[i - 1])
                    try? await Task.sleep(for: .seconds(1.8)); photograph(to: parts[3] + ".\(name).png"); try? await Task.sleep(for: .seconds(2.2))
                }
                note("pages open: \(nav.path.count)")
                nav.back(); try? await Task.sleep(for: .seconds(1)); begin = ProcessInfo.processInfo.systemUptime; note("== the album itself")
                if let album = LibraryStore.shared.albums?.first(where: { $0.ratingKey.hasSuffix("200") }) { nav.open(album) } else { note("no album") }
                try? await Task.sleep(for: .seconds(2.5)); exit(0)
            }
            case "songsmooth": Task { @MainActor in // the way to a song, again and again: how even the pictures come. songsmooth:n
                try? await Task.sleep(for: .seconds(4))
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }), let songs = try? await LibraryStore.shared.client?.tracks(ofAlbum: "200"), let n = Int(parts[1]), let content = window.contentView else { exit(1) }
                func lists(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(lists) }
                let ticks = Ticks(), link = content.displayLink(target: ticks, selector: #selector(Ticks.tick(_:)))
                // Looked for only now and then: walking through all views at every picture would cost more than what's measured.
                weak var list: NSScrollView?
                func find() { list = lists(content).filter { $0.frame.width > 500 && $0.frame.height > 300 && !$0.isHiddenOrHasHiddenAncestor }.last }
                ticks.place = { Double(list?.contentView.bounds.minY ?? 0) }
                link.add(to: .main, forMode: .common)
                for round in 1...4 {
                    nav.open(songs[n - 1]); try? await Task.sleep(for: .seconds(0.4)); find(); ticks.start(); try? await Task.sleep(for: .seconds(1.6)); note("new \(round): \(ticks.moving)")
                    ticks.start(); nav.open(songs[0]); try? await Task.sleep(for: .seconds(1.5)); note("open \(round): \(ticks.moving)")
                    nav.back(); try? await Task.sleep(for: .seconds(1))
                }
                exit(0)
            }
            case "calm": Task { @MainActor in // what goes on by itself after a page has opened, in tenths of a second. calm, calm:album, calm:artist
                try? await Task.sleep(for: .seconds(6))
                let ticks = Ticks(), link = NSApp.windows.first { $0.isVisible && $0.toolbar != nil }!.contentView!.displayLink(target: ticks, selector: #selector(Ticks.tick(_:))); link.add(to: .main, forMode: .common)
                var t = timespec(); func worked() -> Double { clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return Double(t.tv_sec) * 1000 + Double(t.tv_nsec) / 1e6 }
                for _ in 1...3 {
                    let id = LibraryStore.shared.albums!.first { $0.ratingKey.hasSuffix("200") }!.ratingKey
                    ticks.start()
                    var last = worked(), told: [String] = []
                    nav.open(.album(id: id))
                    for _ in 0..<25 { try? await Task.sleep(for: .milliseconds(100)); let now = worked(); told.append(String(format: "%.0f", now - last)); last = now }
                    note("pictures in the first 0.4 s: \(ticks.count(within: 0.4)), work per 100 ms: " + told.joined(separator: " "))
                    nav.back(); try? await Task.sleep(for: .seconds(1.5))
                }
                exit(0)
            }
            case "kitsmooth": Task { @MainActor in // the same way, moved by hand or by AppKit
                try? await Task.sleep(for: .seconds(4))
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }), let content = window.contentView else { exit(1) }
                func lists(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(lists) }
                func top() -> NSScrollView? { lists(content).filter { $0.frame.width > 500 && $0.frame.height > 300 && !$0.isHiddenOrHasHiddenAncestor }.last }
                let ticks = Ticks(), link = content.displayLink(target: ticks, selector: #selector(Ticks.tick(_:)))
                ticks.place = { Double(top()?.contentView.bounds.minY ?? 0) }
                link.add(to: .main, forMode: .common)
                for way in ["hand", "kit", "hand", "kit"] {
                    for (name, y) in [("new", 300.0), ("open", -52.0)] {
                        if name == "new" { nav.open(.album(id: LibraryStore.shared.albums!.first { $0.ratingKey.hasSuffix("200") }!.ratingKey)); try? await Task.sleep(for: .seconds(0.5)) }
                        guard let scroll = top() else { continue }
                        let clip = scroll.contentView, from = clip.bounds.minY; ticks.start()
                        if way == "kit" {
                            NSAnimationContext.runAnimationGroup { $0.duration = 0.55; $0.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); clip.animator().setBoundsOrigin(NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(clip) }
                        } else {
                            let begin = CACurrentMediaTime()
                            ticks.step = { let t = min((CACurrentMediaTime() - begin) / 0.55, 1), e = t * t * (3 - 2 * t); clip.scroll(to: NSPoint(x: 0, y: from + (y - from) * e)); scroll.reflectScrolledClipView(clip); if t == 1 { ticks.step = nil } }
                        }
                        try? await Task.sleep(for: .seconds(1.2)); note("\(way) \(name): \(ticks.moving)")
                    }
                    nav.back(); try? await Task.sleep(for: .seconds(1))
                }
                exit(0)
            }
            case "findkeys": Task { @MainActor in // with "settings": the search with the keyboard alone
                try? await Task.sleep(for: .seconds(4)); let search = AppSettings.nav
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width < 900 && $0.frame.width > 400 }) else { note("no window"); exit(1) }
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); try? await Task.sleep(for: .seconds(0.6))
                func key(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) async {
                    for type in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) } }
                    try? await Task.sleep(for: .milliseconds(150))
                }
                @MainActor func state(_ what: String) { note("\(what): key window \(window.isKeyWindow) cursor in field \(window.firstResponder is NSText) text “\(search.text)” hits \(search.hits.count) chosen \(search.chosen ?? "-") page \(search.page) landed \(search.lit ?? "-")") }
                window.makeFirstResponder(nil); state("before")
                await key(3, "f", .command); state("⌘F")
                for (code, letter) in [(UInt16(31), "o"), (3, "f"), (3, "f"), (37, "l")] { await key(code, letter) }; state("typed offl")
                await key(125, "\u{F701}", [.numericPad, .function]); state("down"); await key(126, "\u{F700}", [.numericPad, .function]); state("up")
                await key(36, "\r"); try? await Task.sleep(for: .seconds(1)); state("return")
                await key(53, "\u{1b}"); state("esc"); await key(53, "\u{1b}"); state("esc again"); note("window still open \(window.isVisible)"); exit(0)
            }
            case "esckeys": Task { @MainActor in // Esc in the sidebar's search ("esckeys") or in the one of the page ("esckeys:page"): empties, then leaves
                try? await Task.sleep(for: .seconds(5)); let onPage = parts.count > 1
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); try? await Task.sleep(for: .seconds(0.6))
                func key(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) async {
                    for type in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) } }
                    try? await Task.sleep(for: .milliseconds(450))
                }
                func search(_ view: NSView) -> NSSearchField? { view as? NSSearchField ?? view.subviews.lazy.compactMap(search).first }
                @MainActor func state(_ what: String) { let text = onPage ? nav.finder?.text.wrappedValue ?? "-" : nav.search; let editor = window.firstResponder as? NSTextView; print("\(what): cursor in \((editor?.delegate as? NSTextField)?.placeholderString ?? (editor == nil ? "no field" : "a field")) selected \(editor?.selectedRange().length ?? 0), text “\(text)”, pages \(nav.path.count), window in front \(window.isKeyWindow)") }
                for round in 1...2 {
                    if onPage { await key(3, "f", .command) } else { window.makeFirstResponder(window.contentView?.superview.flatMap(search)) }; try? await Task.sleep(for: .milliseconds(400)); state("round \(round), in the field")
                    for (code, letter) in [(UInt16(45), "n"), (14, "e"), (31, "o")] { await key(code, letter); state("typed \(letter)") }
                    await key(53, "\u{1b}"); state("esc"); await key(45, "n"); state("typed n"); await key(53, "\u{1b}"); state("esc"); await key(53, "\u{1b}"); state("esc again"); await key(53, "\u{1b}"); state("and once more")
                }
                exit(0)
            }
            case "typing": Task { // puts the cursor into the search field
                try? await Task.sleep(for: .seconds(1.5))
                NSApp.activate(ignoringOtherApps: true)
                func search(_ view: NSView) -> NSSearchField? { view as? NSSearchField ?? view.subviews.lazy.compactMap(search).first }
                if let window = NSApp.windows.first(where: { $0.toolbar != nil }), let field = window.contentView?.superview.flatMap(search) { window.makeKeyAndOrderFront(nil); window.makeFirstResponder(field); print("search ring", field.focusRingType.rawValue) }
            }
            case "filmstage": Task { // the full lyrics while the queue or the sidebar opens or closes
                try? await Task.sleep(for: .seconds(4))
                if parts.contains("queue") { nav.toggleQueue() } else if parts.contains("beside") { nav.moveLyrics(beside: true) } else { NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil) }
                for i in 0..<8 { try? await Task.sleep(for: .milliseconds(i < 6 ? 40 : 350)); photograph(to: "/tmp/stage\(i).png") }
                exit(0)
            }
            case "findfocus": Task { // presses the magnifying glass in the title bar and tells where the cursor is
                try? await Task.sleep(for: .seconds(4))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                window.makeKeyAndOrderFront(nil)
                for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] { if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: window.frame.width - (Double(parts.count > 1 ? parts[1] : "") ?? 34), y: window.frame.height - 26), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: true) } }
                for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(120)); print("cursor in", window.firstResponder.map { String(describing: type(of: $0)) } ?? "-", ((window.firstResponder as? NSTextView)?.delegate as? NSTextField)?.placeholderString ?? "") }
                photograph(to: "/tmp/ff.png")
                exit(0)
            }
            case "fullbar": Task { @MainActor in // real full screen: pictures of the bar with the sidebar open, sliding and closed. Takes over the screen for ten seconds. fullbar:/folder
                try? await Task.sleep(for: .seconds(5))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
                window.collectionBehavior.remove([.fullScreenAuxiliary, .fullScreenNone]); window.collectionBehavior.insert(.fullScreenPrimary)
                try? await Task.sleep(for: .milliseconds(500))
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: Capture.self)
                var taken: [(String, CGImage)] = []
                @MainActor func take(_ name: String) { if let image = capture(.infinite, 1, 0, 1 << 4)?.takeRetainedValue() { taken.append((name, image)) } }
                // When the bar appears, and when it has its grey.
                let began = CACurrentMediaTime(); var told = ""
                let watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, 2_100_000) { _, activity in MainActor.assumeIsolated {
                    func greys(_ v: NSView) -> Int { v.subviews.reduce(0) { $0 + greys($1) + (String(describing: type(of: $1)).contains("TitlebarBackground") && !$1.isHiddenOrHasHiddenAncestor ? 1 : 0) } }
                    let now = NSApp.windows.filter(FullScreenBar.isBar).map { "bar \($0.isVisible) grey \(greys($0.contentView?.superview ?? NSView()))" }.joined() + " full \(window.styleMask.contains(.fullScreen)) inside \(greys(window.contentView?.superview ?? NSView()))"
                    if now != told { told = now; note(String(format: "%.3f ", CACurrentMediaTime() - began) + "\(activity.rawValue) " + now) }
                } }
                CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
                window.toggleFullScreen(nil)
                for i in 0..<14 { take(String(format: "a%02d entering", i)); try? await Task.sleep(for: .milliseconds(90)) }
                for _ in 0..<40 where !window.styleMask.contains(.fullScreen) { try? await Task.sleep(for: .milliseconds(100)) }
                try? await Task.sleep(for: .seconds(1)); take("b sidebar open")
                for w in NSApp.windows where w.isVisible { note("window \(type(of: w)) \(w.frame) full \(w.styleMask.contains(.fullScreen)) under the bar \(w.styleMask.contains(.fullSizeContentView)) content \(w.contentView?.frame.height ?? 0)") }
                withAnimation { nav.columns = .detailOnly }
                for i in 0..<10 { take(String(format: "c%02d closing", i)); try? await Task.sleep(for: .milliseconds(30)) }
                try? await Task.sleep(for: .seconds(0.7)); take("d sidebar closed")
                withAnimation { nav.columns = .all }
                for i in 0..<10 { take(String(format: "e%02d opening", i)); try? await Task.sleep(for: .milliseconds(30)) }
                nav.section = .albums; try? await Task.sleep(for: .seconds(1)); take("f albums")
                nav.toggleQueue(); try? await Task.sleep(for: .seconds(0.8)); take("g queue"); nav.toggleQueue()
                nav.showStage(true); try? await Task.sleep(for: .seconds(0.9)); take("h big player"); nav.showStage(false)
                let before = CGEvent(source: nil)?.location
                CGWarpMouseCursorPosition(CGPoint(x: 700, y: 0))
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: 700, y: 0), mouseButton: .left)?.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .seconds(1.5)); take("i menu bar down")
                if let before { CGWarpMouseCursorPosition(before) }
                window.toggleFullScreen(nil)
                for _ in 0..<40 where window.styleMask.contains(.fullScreen) { try? await Task.sleep(for: .milliseconds(100)) }
                try? await Task.sleep(for: .seconds(0.8)); take("j back in a window")
                for (name, image) in taken { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(parts[1])/\(name).png")) }
                exit(0)
            }
            case "barfilm": Task { // the window while the queue opens and closes beside a page: barfilm:width
                try? await Task.sleep(for: .seconds(5))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                window.setFrame(NSRect(x: 100, y: 100, width: Double(parts.count > 1 ? parts[1] : "") ?? 1180, height: 640), display: true)
                try? await Task.sleep(for: .seconds(1.5))
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: Capture.self)
                var taken: [(String, CGImage)] = []
                for round in ["a", "b"] {
                    nav.toggleQueue()
                    for i in 0..<26 { if let image = capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() { taken.append((String(format: "%@%02d", round, i), image)) }; try? await Task.sleep(for: .milliseconds(12)) }
                    try? await Task.sleep(for: .seconds(1))
                }
                for (name, image) in taken { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp/qf/\(name).png")) }
                exit(0)
            }
            case "flyback": Task { // scrolls, closes the sidebar, opens what's at a point and films the way back. flyback:x:y:scrolled
                try? await Task.sleep(for: .seconds(4))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { exit(1) }
                window.setFrame(NSRect(x: 100, y: 100, width: 1100, height: 600), display: true); try? await Task.sleep(for: .seconds(1))
                func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
                guard let page = all(window.contentView!).filter({ $0.frame.width > 400 && ($0.documentView?.frame.height ?? 0) > $0.frame.height }).last else { print("nothing to scroll"); exit(1) }
                page.contentView.scroll(to: NSPoint(x: 0, y: page.contentView.bounds.minY + (Double(parts.count > 3 ? parts[3] : "") ?? 0))); page.reflectScrolledClipView(page.contentView)
                func tell(_ name: String) { let b = page.contentView.bounds; print(name, "offset", Int(b.minY), "width", Int(b.width), "page", Int(page.documentView?.frame.height ?? 0), "middle", String(format: "%.4f", b.midY / max(page.documentView?.frame.height ?? 1, 1))) }
                try? await Task.sleep(for: .seconds(1)); tell("scrolled"); photograph(to: "/tmp/fb-0.png")
                withAnimation { nav.columns = .detailOnly }
                for i in 1...6 { try? await Task.sleep(for: .milliseconds(60)); tell("closing"); if i % 2 == 0 { photograph(to: "/tmp/fb-\(i / 2).png") } }
                try? await Task.sleep(for: .seconds(1.2)); tell("closed"); photograph(to: "/tmp/fb-4.png")
                for type in [NSEvent.EventType.leftMouseUp, .leftMouseDown] { if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: Double(parts[1]) ?? 0, y: window.frame.height - (Double(parts[2]) ?? 0)), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: true) } }
                try? await Task.sleep(for: .seconds(2)); print("opened", nav.path.count); tell("opened")
                nav.back()
                for i in 5...20 { photograph(to: "/tmp/fb-\(i).png"); try? await Task.sleep(for: .milliseconds(20)) }
                try? await Task.sleep(for: .seconds(1)); tell("back"); photograph(to: "/tmp/fb-21.png")
                withAnimation { nav.columns = .all }
                try? await Task.sleep(for: .seconds(1.2)); tell("sidebar back"); photograph(to: "/tmp/fb-22.png")
                nav.toggleQueue(); try? await Task.sleep(for: .seconds(1.2)); tell("queue"); nav.toggleQueue(); try? await Task.sleep(for: .seconds(1.2)); tell("queue closed")
                withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) { nav.asList.toggle() }
                for i in 23...26 { try? await Task.sleep(for: .milliseconds(90)); photograph(to: "/tmp/fb-\(i).png") }
                try? await Task.sleep(for: .seconds(1)); tell("other look"); photograph(to: "/tmp/fb-27.png")
                exit(0)
            }
            case "settingskey": Task { // the settings window in front, as if clicked
                try? await Task.sleep(for: .seconds(3)); NSApp.activate()
                if let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar == nil && $0.frame.width > 400 }) ?? NSApp.windows.first(where: { $0.isVisible && $0.frame.width < 1000 && $0.frame.width > 400 }) { window.makeKeyAndOrderFront(nil); try? await Task.sleep(for: .seconds(0.8)); print("key", window.isKeyWindow); photograph(to: "/tmp/s2.png", small: true) }
                exit(0)
            }
            case "gatetest": Task { // signs in through the pretend Cloudflare of mock-lidarr.py --gate and looks for music
                try? await Task.sleep(for: .seconds(3))
                print("before", Lidarr.shared.state)
                let window = NSWindow(contentViewController: NSHostingController(rootView: LidarrSignIn()))
                window.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .seconds(3))
                func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
                guard let web = all(window.contentView!).first(where: { $0 is WKWebView }) as? WKWebView else { print("no web view"); exit(1) }
                print("page", web.url?.absoluteString ?? "-", (try? await web.evaluateJavaScript("document.title")) as? String ?? "")
                photograph(to: "/tmp/gate.png", small: true)
                _ = try? await web.evaluateJavaScript("document.getElementById('go').click()")
                try? await Task.sleep(for: .seconds(3))
                print("after", Lidarr.shared.state, "page", web.url?.absoluteString ?? "-")
                let found = await Lidarr.shared.find("juniper", leavingOut: ([], []))
                print("found", found?.albums.map(\.title) ?? [], found?.artists.map(\.title) ?? [])
                exit(0)
            }
            case "dragtest": Task { @MainActor in // drags from a point (from the top left) by dy, then puts it back with the key in putBackKey, or drops it. dragtest:x:y:dx:dy:back|drop:seconds held
                try? await Task.sleep(for: .seconds(6))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }), parts.count > 5, let x = Double(parts[1]), let y = Double(parts[2]), let dx = Double(parts[3]), let dy = Double(parts[4]) else { exit(1) }
                if UserDefaults.standard.bool(forKey: "longQueue") { let songs = Player.shared.upcoming.map(\.track); for _ in 0..<8 { Player.shared.addToQueue(songs) }; try? await Task.sleep(for: .seconds(1)) }
                func scrolled() -> [Int] { func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }; return all(window.contentView!).map { Int($0.contentView.bounds.minY) } }
                let target = window.attachedSheet ?? window, held = parts.count > 6 ? Double(parts[6]) ?? 0.3 : 0.3
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: Capture.self)
                var taken: [(String, CGImage)] = []
                func film(_ name: String, _ count: Int) async { for i in 0..<count { if let image = capture(.null, 1 << 3, UInt32(target.windowNumber), 1)?.takeRetainedValue() { taken.append((String(format: "%@%02d", name, i), image)) }; try? await Task.sleep(for: .milliseconds(12)) } }
                func mouse(_ type: NSEvent.EventType, _ part: Double) { if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x + dx * part, y: target.frame.height - y - dy * part), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) } }
                @MainActor func order() -> String { "sidebar \(SidebarLayout.Part.allCases.flatMap { SidebarLayout.shared.shown($0).map(\.id) })\nshelves \(HomeLayout.shared.shelves.map { "\($0.id)" })\nqueue \(Player.shared.upcoming.map(\.track.title))" }
                func press(_ key: Int) { for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)?.post(tap: .cghidEventTap) } }
                let kept = ["sidebarOrder", "sidebarHidden", "homeShelves"].map { ($0, UserDefaults.standard.object(forKey: $0)) }, before = order(), key = UserDefaults.standard.integer(forKey: "putBackKey")
                note(before); note("scrolled \(scrolled())")
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); try? await Task.sleep(for: .milliseconds(500)) // else the first click only wakes the window
                mouse(.leftMouseDown, 0); try? await Task.sleep(for: .milliseconds(60))
                for i in 1...20 { mouse(.leftMouseDragged, Double(i) / 20); try? await Task.sleep(for: .milliseconds(16)) }
                try? await Task.sleep(for: .seconds(held)); await film("a", 1); note("held, scrolled \(scrolled())")
                if parts[5] == "back", key > 0 { press(key) } else { mouse(.leftMouseUp, 1) }
                await film("a1", 24)
                // Still held: moving on must not pick it up again.
                if parts[5] == "back" { for i in 0..<6 { mouse(.leftMouseDragged, 1 - Double(i) / 12); try? await Task.sleep(for: .milliseconds(16)) }; await film("b", 1); mouse(.leftMouseUp, 0.5) }
                try? await Task.sleep(for: .seconds(0.8)); await film("c", 1)
                let after = order(); note("in the end, scrolled \(scrolled())"); note(after == before ? "SAME ORDER" : "NEW ORDER\n" + after)
                for (name, value) in kept { UserDefaults.standard.set(value, forKey: name) }
                for (name, image) in taken { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp/qf/\(name).png")) }
                exit(0)
            }
            case "press": Task { // a real click with the app in front (points from the top left), then a picture a while later. press:x:y:seconds:path
                try? await Task.sleep(for: .seconds(5))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }), let x = Double(parts[1]), let y = Double(parts[2]) else { exit(1) }
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .milliseconds(400))
                let at = NSPoint(x: x, y: window.frame.height - y)
                CGWarpMouseCursorPosition(CGPoint(x: window.frame.minX + x, y: NSScreen.screens[0].frame.height - window.frame.maxY + y))
                for type in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(event, atStart: false) }
                    try? await Task.sleep(for: .milliseconds(80))
                }
                try? await Task.sleep(for: .seconds(parts.count > 3 ? Double(parts[3]) ?? 1 : 1))
                photograph(to: parts.count > 4 ? String(parts[4]) : "/tmp/press.png")
                if parts.count > 6, let later = Double(parts[5]) { try? await Task.sleep(for: .seconds(later)); photograph(to: String(parts[6])) }
                exit(0)
            }
            case "scrubtest": Task { // clicks the play bar's scrubber (points from the top left) and films the next second. scrubtest:x:y[:paused]
                try? await Task.sleep(for: .seconds(5))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }), let x = Double(parts[1]), let y = Double(parts[2]) else { exit(1) }
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true); try? await Task.sleep(for: .milliseconds(400))
                if parts.count > 3, Player.shared.isPlaying { Player.shared.pause(); try? await Task.sleep(for: .milliseconds(500)) }
                var at = NSPoint(x: x, y: window.frame.height - y)
                CGWarpMouseCursorPosition(CGPoint(x: window.frame.minX + x, y: NSScreen.screens[0].frame.height - window.frame.maxY + y))
                func post(_ type: NSEvent.EventType) {
                    if let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(event, atStart: false) }
                }
                print("before", Player.shared.position, "window", window.frame, "hit", String(describing: window.contentView?.superview?.hitTest(at)), "key", window.isKeyWindow, NSApp.isActive)
                post(.mouseMoved); try? await Task.sleep(for: .milliseconds(100))
                post(.leftMouseDown); try? await Task.sleep(for: .milliseconds(60))
                at.x += 1; post(.leftMouseDragged); try? await Task.sleep(for: .milliseconds(60))
                photograph(to: "/tmp/scrub-down.png")
                post(.leftMouseUp)
                for (i, wait) in [0, 40, 80, 150, 300, 600, 2500].enumerated() {
                    try? await Task.sleep(for: .milliseconds(wait - ([0, 0, 40, 80, 150, 300, 600][i])))
                    if i == 0 { print("settled view?", NSApp.currentEvent?.type.rawValue ?? -1) }
                    photograph(to: "/tmp/scrub\(i).png"); print(wait, "ms", Player.shared.position)
                }
                exit(0)
            }
            case "holdslide": Task { // holds a button (points from the top left), slides onto its bubble and lets go there. holdslide:x:y
                try? await Task.sleep(for: .seconds(5))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }), let x = Double(parts[1]), let y = Double(parts[2]) else { exit(1) }
                window.makeKeyAndOrderFront(nil)
                func post(_ type: NSEvent.EventType, _ at: NSPoint, in target: NSWindow) {
                    if let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(event, atStart: false) }
                }
                let down = NSPoint(x: x, y: window.frame.height - y)
                post(.leftMouseDown, down, in: window)
                try? await Task.sleep(for: .milliseconds(900))
                guard let bubble = NSApp.windows.first(where: { $0.isVisible && $0 !== window && $0.frame.width > 60 && $0.frame.width < 600 }) else { print("no bubble"); post(.leftMouseUp, down, in: window); exit(0) }
                print("bubble at", bubble.frame)
                photograph(to: "/tmp/hs0.png")
                // Where the bubble's middle is, seen from the main window.
                let middle = NSPoint(x: bubble.frame.midX - window.frame.minX, y: bubble.frame.midY - window.frame.minY)
                SidebarMaterial.pretended = nil
                for i in 1...8 { let t = Double(i) / 8; post(.leftMouseDragged, NSPoint(x: down.x + (middle.x - down.x) * t, y: down.y + (middle.y - down.y) * t), in: window); try? await Task.sleep(for: .milliseconds(30)) }
                CGWarpMouseCursorPosition(CGPoint(x: bubble.frame.midX, y: NSScreen.screens[0].frame.height - bubble.frame.midY))
                post(.leftMouseDragged, middle, in: window)
                try? await Task.sleep(for: .milliseconds(200))
                photograph(to: "/tmp/hs1.png")
                post(.leftMouseUp, middle, in: window)
                try? await Task.sleep(for: .milliseconds(600))
                print("fading", String(describing: Player.shared.fading), "playing", Player.shared.isPlaying, "bubble open", bubble.isVisible)
                exit(0)
            }
            case "small": Task { // the window at its smallest: what doesn't fit, page by page. small:width:height
                try? await Task.sleep(for: .seconds(3))
                guard let window = NSApp.windows.first(where: { $0.toolbar != nil }), let root = window.contentView else { exit(1) }
                func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
                window.setFrame(NSRect(x: 200, y: 200, width: Double(parts[1]) ?? 820, height: Double(parts[2]) ?? 520), display: true)
                @MainActor func look(_ name: String) async {
                    try? await Task.sleep(for: .seconds(1.6))
                    let split = all(root).first { $0 is NSSplitView } as? NSSplitView
                    let hidden = all(root.superview!).contains { String(describing: type(of: $0)).contains("ClippedItems") && !$0.isHiddenOrHasHiddenAncestor }
                    print(name, "window", Int(window.frame.width), "×", Int(window.frame.height), "split", split.map { v in "\(Int(v.convert(v.bounds, to: nil).minX)) \(Int(v.frame.width)) " + v.arrangedSubviews.map { "\(Int($0.frame.width))" }.joined(separator: "+") } ?? "-", hidden ? "OVERFLOW" : "")
                    photograph(to: "/tmp/small-\(name).png", small: window.frame.width <= 900)
                }
                for (name, place) in [("home", Route.home), ("albums", .albums), ("artists", .artists), ("genres", .tags(.albumGenres)), ("history", .history), ("collections", .albumCollections), ("downloaded", .downloaded)] { nav.section = place; await look(name) }
                nav.open(.album(id: "100")); await look("album")
                nav.panel = .queue; await look("album+queue")
                nav.panel = .none; nav.moveLyrics(beside: true); await look("album+lyrics")
                nav.moveLyrics(beside: false); await look("stage")
                nav.toggleQueue(); await look("stage+queue")
                exit(0)
            }
            case "windows": Task { try? await Task.sleep(for: .seconds(2.6)); for w in NSApp.windows where w.isVisible { print("window", type(of: w), w.title, "key", w.isKeyWindow, "main", w.isMainWindow, "can be main", w.canBecomeMain, "style", w.styleMask.rawValue, "active", NSApp.isActive) } }
            case "hitches": Task { // opens artists for the first time and again, and tells how long single pictures took
                try? await Task.sleep(for: .seconds(4))
                guard let view = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil })?.contentView else { return }
                let ticks = Ticks(), link = view.displayLink(target: ticks, selector: #selector(Ticks.tick(_:)))
                link.add(to: .main, forMode: .common)
                for id in parts.dropFirst() {
                    ticks.start(); nav.open(.artist(id: id, name: ""))
                    try? await Task.sleep(for: .seconds(1.6)); note("\(id): \(ticks.told)")
                    nav.back(); try? await Task.sleep(for: .seconds(1))
                }
                exit(0)
            }
            case "filmlist": Task {
                    // Eight pictures of the covers rearranging.
                    try? await Task.sleep(for: .seconds(3))
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) { nav.asList.toggle() }
                    for i in 0..<8 { photograph(to: "/tmp/film\(i).png"); try? await Task.sleep(for: .milliseconds(30)) }
                }
            case "filmpage": Task {
                    try? await Task.sleep(for: .seconds(3))
                    nav.open(.album(id: parts[1]))
                    for i in 0..<8 { photograph(to: "/tmp/film\(i).png"); try? await Task.sleep(for: .milliseconds(30)) }
                }
            case "downloaded": nav.section = .downloaded
            case "offline": Task { try? await Task.sleep(for: .seconds(1.5)); LibraryStore.shared.offlineMode = true }
            case "adapttest": Task { await testSlowConnection(); exit(0) }
            case "dlstart": Task {
                    while LibraryStore.shared.playlists == nil { try? await Task.sleep(for: .milliseconds(50)) }
                    Downloads.shared.add(LibraryStore.shared.playlists![0])
                    try? await Task.sleep(for: .seconds(4)); note("leaving at \(Downloads.shared.progress)"); exit(0)
                }
            case "dlcheck": Task { try? await Task.sleep(for: .seconds(2)); note("back: \(Downloads.shared.progress)"); if parts.count > 1 { Downloads.shared.removeAll(); try? await Task.sleep(for: .seconds(1)) }; exit(0) }
            case "downloadtest": Task { await testDownloads(); exit(0) }
            case "download": Task {
                    while LibraryStore.shared.albums == nil { try? await Task.sleep(for: .milliseconds(50)) }
                    if let album = LibraryStore.shared.albums?.first(where: { $0.title == parts[1].replacingOccurrences(of: "_", with: " ") }) { Downloads.shared.add(album); nav.open(album) }
                }
            case "stalltest": Task { // with a server that goes silent in the middle of songs (scripts/dev/stall.py)
                    while LibraryStore.shared.albums == nil { try? await Task.sleep(for: .milliseconds(50)) }
                    Downloads.shared.removeAll(); try? await Task.sleep(for: .seconds(1))
                    let began = Date()
                    Downloads.shared.add(LibraryStore.shared.albums![5])
                    try? await Task.sleep(for: .seconds(2))
                    while Downloads.shared.isBusy, Date().timeIntervalSince(began) < 400 { try? await Task.sleep(for: .seconds(1)) }
                    note("after \(Int(Date().timeIntervalSince(began))) s: \(Downloads.shared.progress)"); Downloads.shared.removeAll(); try? await Task.sleep(for: .seconds(1)); exit(0)
                }
            case "editshelf": HomeLayout.shared.edited = HomeLayout.shared.shelves[Int(parts[1]) ?? 0].id; HomeLayout.shared.isEditing = true
            case "customize": HomeLayout.shared.isEditing = true
            case "shelves":
                for (i, look) in Shelf.Display.allCases.enumerated() where HomeLayout.shared.shelves.indices.contains(i) { HomeLayout.shared.shelves[i].display = look; HomeLayout.shared.shelves[i].limit = look.usual }
            case "clicktest": Task { await testClicks(); exit(0) }
            case "autotest": Task { await testAutoplay(); exit(0) }
            case "queuetest": Task { await testQueue(); exit(0) }
            case "dark": UserDefaults.standard.set("dark", forKey: "look")
            case "light": UserDefaults.standard.set("light", forKey: "look")
            case "shot": Task { try? await Task.sleep(for: .seconds(parts.count > 2 ? Double(parts[2]) ?? 3.5 : 3.5)); photograph(to: parts[1], small: steps.contains("settings") || steps.contains("popover")); exit(0) }
            case "play":
                Task {
                    while LibraryStore.shared.albums == nil { try? await Task.sleep(for: .milliseconds(50)) }
                    let id = LibraryStore.shared.albums?.first { $0.ratingKey == "200" }?.ratingKey ?? LibraryStore.shared.albums?.first?.ratingKey ?? ""
                    guard var tracks = try? await LibraryStore.shared.client?.tracks(ofAlbum: id) else { return }
                    if parts.count > 2 { // play:47:Sunday Morning, with _ for spaces: the album's first song, then this playlist
                        for _ in 0..<60 where LibraryStore.shared.playlists == nil { try? await Task.sleep(for: .milliseconds(50)) }
                        if let list = LibraryStore.shared.playlists?.first(where: { $0.title == parts[2].replacingOccurrences(of: "_", with: " ") }), let songs = try? await LibraryStore.shared.tracks(for: list) { tracks = [tracks[0]] + songs }
                    }
                    Player.shared.play(tracks, startingAt: 0, context: id)
                    if parts.count > 1, let at = Double(parts[1]) { Player.shared.seek(to: at) }
                }
            default: break
            }
        }
    }

    /// Whether the big player still has its cover after opening, closing and changing songs in every order. Saves a picture whenever it's gone.
    @MainActor private static func huntCover(_ folder: String, rounds: Int, _ parts2: String) async {
        let nav = Navigator.shared, player = Player.shared, store = LibraryStore.shared
        while store.albums == nil { try? await Task.sleep(for: .milliseconds(50)) }
        var songs: [Item] = []
        for album in (store.albums ?? []).prefix(6) { if let first = try? await store.tracks(for: album) { songs += first.prefix(1) } }
        player.play(songs, startingAt: 0)
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        /// How uneven the picture is where the cover belongs. The backdrop is almost flat.
        func contrast(_ path: String) -> Double {
            photograph(to: path)
            guard let data = FileManager.default.contents(atPath: path), let image = NSBitmapImageRep(data: data) else { return -1 }
            let w = image.pixelsWide, h = image.pixelsHigh, left = Int(Double(w) * 0.12), middle = Int(Double(w) * 0.36)
            var all: [Double] = []
            for x in stride(from: left, to: middle, by: 9) { for y in stride(from: h / 5, to: h / 2, by: 9) { if let c = image.colorAt(x: x, y: y) { all.append(c.redComponent + c.greenComponent + c.blueComponent) } } }
            let mean = all.reduce(0, +) / Double(max(all.count, 1))
            return (all.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(max(all.count, 1))).squareRoot()
        }
        await pause(2500)
        nav.columns = .detailOnly
        await pause(700)
        let ways: [(String, () async -> Void)] = [
            ("open", { nav.showStage(true) }),
            ("open paused", { player.pause(); nav.showStage(true) }),
            ("twice", { nav.showStage(true); await pause(.random(in: 20...500)); nav.showStage(false); await pause(.random(in: 20...500)); nav.showStage(true) }),
            ("song while opening", { nav.showStage(true); await pause(.random(in: 0...500)); player.next() }),
            ("song before opening", { player.next(); await pause(.random(in: 0...500)); nav.showStage(true) }),
            ("there and back", { nav.showStage(true); await pause(900); player.next(); await pause(.random(in: 20...650)); player.previous() }),
            ("many songs", { nav.showStage(true); await pause(900); for _ in 0..<4 { player.next(); await pause(.random(in: 20...250)) } }),
            ("beside and back", { nav.showStage(true); await pause(.random(in: 100...900)); nav.moveLyrics(beside: true); await pause(.random(in: 20...700)); nav.moveLyrics(beside: false) }),
            ("queue", { nav.showStage(true); await pause(.random(in: 50...600)); nav.toggleQueue(); await pause(.random(in: 50...600)); nav.toggleQueue() }),
            ("sidebar", { nav.showStage(true); await pause(.random(in: 50...600)); withAnimation { nav.columns = .all }; await pause(.random(in: 50...600)); withAnimation { nav.columns = .detailOnly } }),
        ]
        let window = NSApp.windows.first { $0.toolbar != nil }!, size = window.frame
        func width(_ w: CGFloat, animated: Bool = false) { window.setFrame(CGRect(x: size.minX, y: size.minY, width: w, height: size.height), display: true, animate: animated) }
        let hidden: [(String, () async -> Void)] = [
            ("out while opening", { nav.showStage(true); await pause(.random(in: 0...300)); window.orderOut(nil); await pause(1500); window.orderFrontRegardless() }),
            ("opened out of sight", { window.orderOut(nil); await pause(300); nav.showStage(true); await pause(1500); window.orderFrontRegardless() }),
            ("song out of sight", { nav.showStage(true); await pause(1200); window.orderOut(nil); await pause(300); player.next(); await pause(1500); window.orderFrontRegardless() }),
            ("songs out of sight", { nav.showStage(true); await pause(1200); window.orderOut(nil); await pause(300); for _ in 0..<3 { player.next(); await pause(800) }; window.orderFrontRegardless() }),
            ("out as the song changes", { nav.showStage(true); await pause(1200); player.next(); await pause(.random(in: 0...400)); window.orderOut(nil); await pause(1500); window.orderFrontRegardless() }),
            ("back as the song changes", { nav.showStage(true); await pause(1200); window.orderOut(nil); await pause(700); player.next(); window.orderFrontRegardless() }),
            ("pause out of sight", { nav.showStage(true); await pause(1200); window.orderOut(nil); await pause(300); player.pause(); await pause(1200); window.orderFrontRegardless() }),
            ("narrow and wide", { nav.showStage(true); await pause(.random(in: 0...900)); width(700); await pause(.random(in: 0...600)); width(size.width) }),
            ("narrow, song, wide", { nav.showStage(true); await pause(900); width(700); player.next(); await pause(.random(in: 0...600)); width(size.width) }),
            ("opened narrow", { width(700); await pause(300); nav.showStage(true); await pause(.random(in: 0...600)); width(size.width) }),
            ("minimised", { nav.showStage(true); await pause(.random(in: 0...900)); window.miniaturize(nil); await pause(900); player.next(); await pause(900); window.deminiaturize(nil); await pause(900) }),
        ]
        for round in 0..<rounds {
            for (i, way) in (parts2 == "hidden" ? hidden : ways).enumerated() {
                await way.1()
                await pause(1500)
                let path = "\(folder)/\(round)-\(i).png", c = contrast(path)
                note("\(round) \(way.0): \(String(format: "%.3f", c)), flight \(nav.flight == nil ? "none" : "open"), stage \(nav.stage)")
                if nav.panel != .none { nav.panel = .none }
                nav.showStage(false)
                await pause(900)
                if !player.isPlaying { player.toggle() }
            }
        }
    }

    private static func note(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }

    /// For mock-plex.py --slow: how playback copes with files that arrive slower than they play.
    @MainActor private static func testSlowConnection() async {
        let store = LibraryStore.shared, player = Player.shared
        while store.playlists == nil { try? await Task.sleep(for: .milliseconds(50)) }
        guard let tracks = try? await store.tracks(for: store.playlists![0]) else { return }
        let heavy = tracks.sorted { ($0.part?.bitrate ?? 0) > ($1.part?.bitrate ?? 0) }
        AudioCache.clear()
        player.play(Array(heavy.prefix(6)), startingAt: 0)
        var waited = 0.0
        for i in 0..<60 {
            try? await Task.sleep(for: .seconds(1))
            if player.isWaiting { waited += 1 }
            if i % 4 == 3 { note("\(i + 1) s: “\(player.track?.title ?? "")” (\(player.track?.part?.bitrate ?? 0) kbps) at \(String(format: "%.1f", player.position)), waiting \(player.isWaiting), converted \(player.currentAudio?.converted ?? false), speed \(Int(Bandwidth.kbps ?? 0)) kbps") }
        }
        note("waited \(waited) s of 60")
    }

    /// Downloads an album, a converted one and a playlist, then goes offline and looks what's left.
    @MainActor private static func testDownloads() async {
        let store = LibraryStore.shared, player = Player.shared, downloads = Downloads.shared
        while store.albums == nil || store.playlists == nil { try? await Task.sleep(for: .milliseconds(50)) }
        guard let client = store.client, let albums = store.albums, albums.count > 2 else { return }
        downloads.removeAll(); store.offlineMode = false
        func wait(_ what: String) async {
            let began = Date()
            while downloads.isBusy, Date().timeIntervalSince(began) < 60 { try? await Task.sleep(for: .milliseconds(100)) }
            note("\(what): \(downloads.progress), \(downloads.totalSize) bytes, \(String(format: "%.1f", Date().timeIntervalSince(began))) s, \(downloads.obstacle ?? "")")
        }
        UserDefaults.standard.set("original", forKey: "downloadQuality")
        downloads.add(albums[0]); note("state: \(downloads.state(of: albums[0]))"); await wait("album")
        UserDefaults.standard.set("low", forKey: "downloadQuality")
        downloads.add(albums[1]); await wait("converted album")
        note("converted songs: \(downloads.songs.values.filter { $0.kbps != nil }.count)")
        if let list = store.playlists?.first { downloads.add(list); await wait("playlist \(list.title)") }
        UserDefaults.standard.removeObject(forKey: "downloadQuality")
        note("states: \(albums.prefix(3).map { "\(downloads.state(of: $0))" })")
        store.offlineMode = true
        note("offline: \(store.albums?.count ?? 0) albums, \(store.artists?.count ?? 0) artists, \(store.playlists?.count ?? 0) playlists")
        for album in albums.prefix(3) {
            let tracks = (try? await client.tracks(ofAlbum: album.ratingKey)) ?? []
            player.play(tracks, startingAt: 0, context: album.ratingKey, title: album.title)
            try? await Task.sleep(for: .seconds(1.5))
            note("\(album.title): playing \(player.isPlaying) at \(String(format: "%.1f", player.position)), \(player.details.codec), converted \(player.details.converted), available \(tracks.filter(player.isAvailable).count) of \(tracks.count)")
        }
        store.offlineMode = false
        downloads.remove(albums[0]); downloads.remove(albums[1])
        note("after removing two albums: \(downloads.progress)")
        downloads.removeAll()
        try? await Task.sleep(for: .seconds(1))
        note("after removing all: \(DownloadFiles.sizes().count) files")
    }

    /// Plays an album to its end a few times over and prints what autoplay adds.
    @MainActor private static func testAutoplay() async {
        let store = LibraryStore.shared, player = Player.shared
        while store.albums == nil { try? await Task.sleep(for: .milliseconds(50)) }
        guard let client = store.client, let albums = store.albums else { return }
        let byArtist = Dictionary(grouping: albums, by: { $0.parentRatingKey ?? "" })
        guard let some = byArtist.values.filter({ $0.count >= 2 }).max(by: { $0[0].artistName > $1[0].artistName })?.sorted(by: { ($0.year ?? 0) < ($1.year ?? 0) }) else { return }
        note("albums: " + some.map { "\($0.title) (\($0.year ?? 0))" }.joined(separator: ", "))
        for (after, portion) in [("next", "songs"), ("previous", "songs"), ("next", "albums"), ("similar", "albums")] {
            UserDefaults.standard.set(after, forKey: "autoplayAfterAlbum"); UserDefaults.standard.set(portion, forKey: "autoplayPortion")
            let start = some[1], tracks = (try? await client.tracks(ofAlbum: start.ratingKey)) ?? []
            player.clear()
            player.play(tracks, startingAt: 1, shuffled: false, context: start.ratingKey, title: start.title)
            note("\(after), \(portion): starts with \(start.title) song 2, previous is “\(player.queue.first?.track.title ?? "")”")
            for _ in 0..<(some.count + 1) {
                if let last = player.queue.last { player.jump(to: last); player.clear(.context) }
                for _ in 0..<40 where player.upcoming.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
                let new = player.upcoming(.autoplay).map(\.track)
                note("   \(new.count) songs: " + Set(new.map { "\($0.artistName) – \($0.albumName)" }).sorted().prefix(4).joined(separator: " | ") + (new.map(\.index).compactMap { $0 } == new.map(\.index).compactMap { $0 }.sorted() ? "  in order" : ""))
            }
        }
        for key in ["autoplayAfterAlbum", "autoplayPortion"] { UserDefaults.standard.removeObject(forKey: key) }
    }

    private static func cpuTime() -> Double {
        var use = rusage(); getrusage(RUSAGE_SELF, &use)
        return Double(use.ru_utime.tv_sec + use.ru_stime.tv_sec) + Double(use.ru_utime.tv_usec + use.ru_stime.tv_usec) / 1e6
    }
    private static func cpuShare(over seconds: Double) async -> Double {
        let before = cpuTime()
        try? await Task.sleep(for: .seconds(seconds))
        return (cpuTime() - before) / seconds * 100
    }

    /// Sends trackpad scrolling through the window and times what each step costs on the main thread.
    @MainActor private static func testScrolling(pointer: Bool = false) async {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 500 }) else { return }
        let center = CGPoint(x: window.frame.midX, y: (NSScreen.screens[0].frame.height) - window.frame.midY)
        var costs: [Double] = []
        let before = cpuTime(), began = CFAbsoluteTimeGetCurrent()
        for i in 0..<360 {
            let start = CFAbsoluteTimeGetCurrent()
            if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: i % 240 < 200 ? -45 : 90, wheel2: 0, wheel3: 0) {
                cg.location = center
                cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                if let event = NSEvent(cgEvent: cg) { (window.contentView?.hitTest(window.contentView!.convert(NSPoint(x: window.frame.width * 0.6, y: window.frame.height / 2), from: nil)) ?? window.contentView)?.scrollWheel(with: event) }
            }
            if pointer, let e = NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: window.frame.width * 0.6 + Double(i % 2), y: window.frame.height / 2), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { NSApp.sendEvent(e) }
            window.displayIfNeeded()
            CATransaction.flush()
            costs.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            try? await Task.sleep(for: .milliseconds(8))
        }
        let sorted = costs.sorted()
        print(String(format: "scroll: median %.1f ms, p95 %.1f ms, worst %.1f ms, over 8 ms: %d of %d, cpu %.0f %%", sorted[sorted.count / 2], sorted[sorted.count * 95 / 100], sorted.last!, costs.filter { $0 > 8.3 }.count, costs.count,
                     (cpuTime() - before) / (CFAbsoluteTimeGetCurrent() - began) * 100))
    }

    /// The queue's rules, checked on the real player with the demo library.
    @MainActor private static func testQueue() async {
        let player = Player.shared, nav = Navigator.shared
        guard let client = LibraryStore.shared.client, let a = try? await client.tracks(ofAlbum: "200"), let b = try? await client.tracks(ofAlbum: "201") else { print("✗ no library"); return }
        func check(_ name: String, _ ok: Bool) { print(ok ? "✓" : "✗", name) }
        func now() -> String { player.track?.ratingKey ?? "-" }
        func keys(_ source: Player.Source) -> [String] { player.upcoming(source).map(\.track.ratingKey) }
        let ak = a.map(\.ratingKey), bk = b.map(\.ratingKey)
        for _ in 0..<50 where LibraryStore.shared.albums == nil { try? await Task.sleep(for: .milliseconds(100)) }
        player.autoplay = false
        player.play(a, startingAt: 1, shuffled: false, context: "200", title: "A")
        check("album continues after the chosen song", now() == ak[1] && keys(.context) == Array(ak[2...]))
        player.addToQueue([b[0]]); player.addToQueue([b[1]]); player.playNext([b[2]])
        check("own picks in order, Play Next first", keys(.user) == [bk[2], bk[0], bk[1]])
        player.seek(to: 15); try? await Task.sleep(for: .seconds(1.5))
        player.next()
        check("own picks play before the album", now() == bk[2])
        player.toggleShuffle()
        check("shuffle leaves own picks alone", keys(.user) == [bk[0], bk[1]] && Set(keys(.context)) == Set(ak))
        player.toggleShuffle()
        check("shuffle off continues the album", now() == bk[2] && keys(.user) == [bk[0], bk[1]] && keys(.context) == Array(ak[2...]))
        player.jump(to: player.upcoming(.context)[1])
        check("Play Now leaves the rest of the queue alone", now() == ak[3] && keys(.user) == [bk[0], bk[1]] && keys(.context) == [ak[2]] + ak[4...])
        player.previous()
        check("back to the song before Play Now", now() == bk[2] && player.upcoming.first?.track.ratingKey == ak[3])
        player.next()
        check("the whole queue, from its start", player.wholeQueue.map(\.ratingKey).prefix(2) == [ak[1], ak[3]])
        player.clear(.user)
        check("clear", keys(.user).isEmpty)
        player.undo()
        check("undo", keys(.user) == [bk[0], bk[1]])
        player.move(.user, from: [1], to: 0)
        check("reorder", keys(.user) == [bk[1], bk[0]])
        player.promote([player.upcoming(.context)[2].id], first: true)
        check("move to front", keys(.user).first == ak[5])
        player.play(b, context: "201", title: "B")
        check("starting another album keeps own picks", now() == bk[0] && keys(.user) == [ak[5], bk[1], bk[0]] && keys(.context) == Array(bk[1...]))
        player.previous()
        check("back beyond the start of the album", now() == ak[3] && keys(.user) == [ak[5], bk[1], bk[0]])
        player.next()
        check("and forward into it again", now() == bk[0] && keys(.context) == Array(bk[1...]))
        player.clear(.user); player.clear(.context)
        player.autoplay = true
        for _ in 0..<50 where keys(.autoplay).isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        check("autoplay finds \(keys(.autoplay).count) other songs", keys(.autoplay).count >= 3 && Set(keys(.autoplay)).isDisjoint(with: [now()]))
        player.addToQueue([a[0]])
        check("own picks go before autoplay", player.upcoming.first?.track.ratingKey == ak[0])
        for _ in 0..<30 where Preloader.shared.ready.count < 3 { try? await Task.sleep(for: .milliseconds(500)) }
        check("downloads ahead: \(Preloader.shared.ready.count) ready", Preloader.shared.ready.count >= 3)
        player.seek(to: player.duration - 1.5)
        try? await Task.sleep(for: .seconds(3.5))
        check("next song starts by itself", now() == ak[0] && player.isPlaying)
        check("history", player.history.last?.track.ratingKey == bk[0])
        player.autoplay = false
        check("autoplay off removes its songs", keys(.autoplay).isEmpty)
        nav.open(.album(id: "200")); nav.showStage(true)
        nav.search = "neon"
        check("typing closes pages and lyrics", nav.path.isEmpty && !nav.stage)
        nav.open(.album(id: "200"))
        check("results stay behind an opened page", nav.search == "neon" && nav.path.count == 1)
        player.autoplay = true
    }

    /// Takes a playing song apart and reports how long everything takes.
    @MainActor private static func testKaraoke() async {
        setlinebuf(stdout)
        let player = Player.shared, karaoke = Karaoke.shared, began = Date()
        func log(_ text: String) { print(String(format: "%6.1f s  ", Date().timeIntervalSince(began)) + text) }
        log("model: \(KaraokeModel.shared.state)")
        for _ in 0..<50 where !player.isPlaying { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(2))
        karaoke.turnOn()
        var heard = false, song = player.track?.title, last = -1.0
        for _ in 0..<(Int(ProcessInfo.processInfo.environment["SECONDS"] ?? "") ?? 60) * 4 {
            try? await Task.sleep(for: .milliseconds(250))
            if karaoke.isHeard != heard { heard = karaoke.isHeard; log("\(heard ? "voices out" : "voices in") at \(String(format: "%.1f", player.position))") }
            if player.track?.title != song { song = player.track?.title; log("next song: \(song ?? "-"), voices out: \(karaoke.isHeard)") }
            if karaoke.progress - last > 0.24 || karaoke.progress < last { last = karaoke.progress; log(String(format: "%.0f %% done, position %.1f, waiting: %@", last * 100, player.position, "\(player.isWaiting)")) }
            if let problem = karaoke.problem { log(problem); break }
        }
        karaoke.level = 0.5
        log("half the voices: \(karaoke.isHeard), \(player.voice)")
        karaoke.level = 0
        karaoke.turnOff()
        log("off: voices out: \(karaoke.isHeard), \(player.voice), playing: \(player.isPlaying)")
        try? await Task.sleep(for: .seconds(1))
        karaoke.turnOn()
        log("on again: voices out: \(karaoke.isHeard), \(player.voice)")
        print(String(format: "memory %.0f MB", Double(footprint()) / 1e6))
    }

    /// Karaoke with all of the voices left in has to sound exactly like the song: switches it on and off and looks for any difference in what goes out.
    @MainActor private static func testSwap() async {
        setlinebuf(stdout)
        final class Tape: @unchecked Sendable { let lock = NSLock(); var all: [Float] = []; func add(_ p: UnsafePointer<Float>, _ n: Int) { lock.withLock { all.append(contentsOf: UnsafeBufferPointer(start: p, count: n)) } } }
        let player = Player.shared, karaoke = Karaoke.shared, tape = Tape()
        for _ in 0..<100 where !player.isPlaying || player.details.codec.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        karaoke.level = 1
        player.audio.log = { print("  " + $0) }
        try? await Task.sleep(for: .seconds(1))
        player.audio.record { tape.add($0, $1) }
        var last = false, changes: [(Bool, Int)] = []
        func watch(_ seconds: Double, until: () -> Bool = { false }) async {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end, !until() {
                try? await Task.sleep(for: .milliseconds(20))
                if player.details.karaoke != last { last = player.details.karaoke; let n = tape.lock.withLock { tape.all.count }; changes.append((last, n)); print(String(format: "  %@ at %.2f s of the recording", last ? "taken apart" : "original", Double(n) / 48000)) }
            }
        }
        // Mono on and off, remembered for the song.
        if let track = player.track {
            Mono.shared.set(track, true); try? await Task.sleep(for: .seconds(1.2)); let on = player.details.mono
            Mono.shared.set(track, false); try? await Task.sleep(for: .seconds(1.2))
            print(on && !player.details.mono && player.isPlaying ? "✓ mono on and off" : "✗ mono: \(on) \(player.details.mono)")
            Mono.shared.set(track, true); player.next(); try? await Task.sleep(for: .seconds(1.5)); let other = player.details.mono
            player.previous(); try? await Task.sleep(for: .seconds(1.5))
            print(!other && player.details.mono ? "✓ only this song, and remembered" : "✗ remembered: \(other) \(player.details.mono)")
            Mono.shared.set(track, false); try? await Task.sleep(for: .seconds(1.2)); player.seek(to: 5); try? await Task.sleep(for: .seconds(1)); tape.lock.withLock { tape.all = [] }
        }
        await watch(1)
        for round in 1...3 {
            let began = Date()
            karaoke.turnOn(); await watch(40) { karaoke.isHeard }
            print(String(format: "on %d: heard after %.2f s, progress %.0f %%", round, Date().timeIntervalSince(began), karaoke.progress * 100))
            await watch(1.5)
            karaoke.turnOff(); await watch(2)
        }
        guard let item = player.currentAudio, let name = item.cacheName, let decoder = try? AudioDecoder(source: StreamSource(url: item.url, headers: item.headers, cacheName: name), hint: item.fileName, rate: AudioPlayer.rate) else { print("✗ no original"); return }
        var original: [Float] = [], l = [Float](repeating: 0, count: 4096), r = l
        while original.count < 48000 * 120, case let n = (try? decoder.decode(&l, &r, frames: 4096)) ?? 0, n > 0 { original += l[0..<n] }
        let heard = tape.lock.withLock { tape.all }
        // Where the recording begins in the song.
        let probe = Array(heard[4800..<9600]); var best = (Float.infinity, 0)
        for at in stride(from: 0, to: original.count - 4800, by: 1) {
            var d: Float = 0; for i in stride(from: 0, to: 4800, by: 37) { let x = original[at + i] - probe[i]; d += x * x; if d > best.0 { break } }
            if d < best.0 { best = (d, at - 4800) }
        }
        // How far each second is from where it should be, in samples.
        print("  shift: " + stride(from: 9600, to: min(heard.count, original.count - best.1) - 6000, by: 24000).map { at in
            var found = (Float.infinity, 0)
            for lag in -1500...1500 where best.1 + at + lag >= 0 { var d: Float = 0; for i in stride(from: 0, to: 4800, by: 7) { let x = original[best.1 + at + lag + i] - heard[at + i]; d += x * x; if d > found.0 { break } }; if d < found.0 { found = (d, lag) } }
            return String(found.1)
        }.joined(separator: " "))
        var worst: (Float, Int) = (0, 0), off = 0
        for block in stride(from: 4800, to: min(heard.count, original.count - best.1) - 480, by: 480) {
            var d: Float = 0, s: Float = 1e-9, low: Float = 0
            for i in block..<(block + 480) { let o = original[best.1 + i]; low += (o - heard[i] - low) * 0.12; d += low * low; s += o * o } // below 1 kHz: higher up, half a sample already counts
            let share = (d / max(s, 480 * 1e-6)).squareRoot()
            if share > worst.0 { worst = (share, block) }
            if share > 0.12 { off += 1 }
        }
        print(String(format: "%@ %.1f s recorded, %d switches. Largest difference %.2f %% at %.2f s, %d of %d blocks off", off == 0 ? "✓" : "✗", Double(heard.count) / 48000, changes.count, worst.0 * 100, Double(worst.1) / 48000, off, heard.count / 480))
    }

    private static func footprint() -> UInt64 {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return info.phys_footprint
    }

    /// Several servers as one: VIEBTUNE_SERVER="http://one,http://two".
    @MainActor private static func testMerging() async {
        func check(_ name: String, _ ok: Bool) { print(ok ? "✓" : "✗", name) }
        func album(_ id: String, _ artist: String, _ title: String, _ year: Int?) -> Item { Item(kind: .album, ratingKey: id, key: "", title: title, parentTitle: artist, year: year, smart: false) }
        func ids(_ lists: [[Item]]) -> [String] { MergedClient.merge(lists).map(\.ratingKey) }
        check("spelling doesn't matter", ids([[album("a~1", "The Beatles", "Sgt. Pepper’s Lonely Hearts Club Band", 1967)], [album("b~9", "Beatles", "Sgt Peppers Lonely Hearts Club Band", 2017)]]) == ["a~1+b~9"])
        check("editions stay apart", ids([[album("a~1", "X", "Y", 2000)], [album("b~1", "X", "Y (Deluxe)", 2000)]]).count == 2)
        check("same title, different albums", ids([[album("a~1", "Weezer", "Weezer", 1994), album("a~2", "Weezer", "Weezer", 2001)], [album("b~1", "Weezer", "Weezer", 2001), album("b~2", "Weezer", "Weezer", 2008)]]) == ["a~1", "a~2+b~1", "b~2"])
        check("never within one library", ids([[album("a~1", "X", "Y", 2000), album("a~2", "X", "Y", 2000)], []]).count == 2)
        check("titles of signs", ids([[album("a~1", "X", "÷", 2017), album("a~2", "X", "×", 2014)], [album("b~1", "X", "×", 2014)]]) == ["a~1", "a~2+b~1"])
        func song(_ id: String, _ title: String, _ n: Int, _ codec: String, _ rate: Int) -> Item { Item(kind: .track, ratingKey: id, key: "", title: title, index: n, duration: 200_000, smart: false, part: .init(key: id, codec: codec, bitrate: rate)) }
        let mix = MergedClient.mergeSongs([[song("a~1", "One", 1, "mp3", 320), song("a~2", "Two", 2, "flac", 900)], [song("b~1", "One", 1, "flac", 800), song("b~2", "Two", 2, "aac", 256), song("b~3", "Three", 3, "mp3", 128)]], album: true)
        check("best copy of every song, gaps filled", mix.map(\.ratingKey) == ["b~1", "a~2", "b~3"])

        let store = LibraryStore.shared
        for _ in 0..<100 where store.collections == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let client = store.client, let albums = store.albums, let artists = store.artists else { print("✗ no library"); return }
        print("  \(store.sources.count) libraries: \(albums.count) albums (\(albums.filter { $0.ratingKey.contains("+") }.count) more than once), \(artists.count) artists (\(artists.filter { $0.ratingKey.contains("+") }.count)), \(store.playlists?.count ?? 0) playlists")
        if let one = albums.first(where: { $0.ratingKey.contains("+") }) {
            let tracks = (try? await client.tracks(ofAlbum: one.ratingKey)) ?? []
            check("“\(one.title)”: \(tracks.count) songs, each once", !tracks.isEmpty && Set(tracks.map { MergedClient.normal($0.title) }).count == tracks.count)
            check("a song leads to the merged album", (try? await client.item(tracks[0].parentRatingKey ?? ""))??.ratingKey == one.ratingKey)
            check("cover", client.imageRequest(one.thumb ?? "", size: 100) != nil)
        }
        if let artist = artists.first(where: { $0.ratingKey.contains("+") }) {
            let found = (try? await client.albums(ofArtist: artist.ratingKey, library: "")) ?? []
            check("albums of \(artist.title): \(found.count), no doubles", !found.isEmpty && Set(found.map { $0.title + "\($0.year ?? 0)" }).count == found.count)
        }
        let found = (try? await client.search("neon", library: "")) ?? []
        check("search: \(found.map(\.title).prefix(4))", !found.isEmpty && Set(found.map(\.ratingKey)).count == found.count)
        let genres = (try? await client.tags(.albumGenres, library: "")) ?? []
        check("\(genres.count) genres, each once", Set(genres.map(\.title)).count == genres.count)
        if let genre = genres.first(where: { $0.id.contains("+") }) { check("albums in \(genre.title)", (try? await client.tagItems(.albumGenres, tag: genre.id, library: "", limit: nil))?.isEmpty == false) }
        let folders = (try? await client.folder("", parent: nil)) ?? []
        check("folders: \(folders.map(\.title))", folders.count == store.sources.count)
        if let route = folders.last.flatMap(Route.init), case .folder(let id, _) = route { check("a folder opens", (try? await client.folder("", parent: id))?.isEmpty == false) }
        if let last = store.sources.last, let server = store.servers.first(where: { $0.id == last.server }) {
            store.set(last.library, on: server, to: false)
            try? await Task.sleep(for: .seconds(2))
            check("switched off: \(store.albums?.count ?? 0) albums", store.sources.count == 1 && store.albums?.contains { $0.ratingKey.contains("+") } == false)
        }
    }

    /// Returns true if a command ran.
    static func run(_ args: [String]) -> Bool {
        guard args.count > 1 else { return false }
        switch args[1] {
        case "--convert" where args.count > 5: convert(args)
        case "--loudness": for path in args.dropFirst(2) {
            let source = StreamSource(url: URL(string: path)!, headers: [:], cacheName: nil)
            guard let decoder = try? AudioDecoder(source: source, hint: path, rate: 48_000) else { print("can't open"); continue }
            let start = Date()
            print(Loudness.level { try? decoder.decode($0, $1, frames: $2) } ?? [], String(format: "%.2f s", Date().timeIntervalSince(start)))
        }
        case "--probe": probe(Set(args.dropFirst(2)))
        case "--ask": ask(args.dropFirst(2).map { $0 })
        case "--decode": decode(args.dropFirst(2).map { $0 })
        case "--seek": seek(args.dropFirst(2).map { $0 })
        case "--stems" where args.count > 3: stems(args)
        case "--blend" where args.count > 4: blend(args)
        case "--mix" where args.count > 4: mix(args)
        case "--player": player(args.dropFirst(2).map { $0 })
        case "--start" where args.count > 3: start(Double(args[2]) ?? 10, args.dropFirst(3).compactMap { URL(string: $0) })
        case "--search" where args.count > 2: search(args.dropFirst(2).map { $0 })
        case "--lookup" where args.count > 3: lookup(args)
        default: return false
        }
        return true
    }

    /// Reads from the real server, one path after another, and only from its library: --ask '/library/sections'. Prints no addresses or tokens.
    private static func ask(_ paths: [String]) {
        struct Kept: Decodable { var addresses: [String: String] }
        guard let kept = (try? Data(contentsOf: AnswerCache.directory.appendingPathComponent("library.snapshot"))).flatMap({ try? JSONDecoder().decode(Kept.self, from: $0) }),
              let servers = Keychain.read("plexServers").flatMap({ try? JSONDecoder().decode([MusicServer].self, from: Data($0.utf8)) }) else { print("nothing saved"); return }
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for (i, server) in servers.enumerated() {
                guard let address = kept.addresses[server.id] else { continue }
                for path in paths where path.hasPrefix("/library/") || path.hasPrefix("/playlists") {
                    guard let url = URL(string: address + path) else { print("bad path"); continue }
                    var request = URLRequest(url: url, timeoutInterval: 60)
                    request.httpMethod = "GET"
                    for (k, v) in PlexIdentity.headers(token: server.token) { request.setValue(v, forHTTPHeaderField: k) }
                    let got = try? await HTTP.session.data(for: request)
                    print("### \(i) \((got?.1 as? HTTPURLResponse)?.statusCode ?? 0) \(path)")
                    print(String(decoding: got?.0 ?? Data(), as: UTF8.self).replacingOccurrences(of: server.id, with: "SERVER").replacingOccurrences(of: server.token, with: "TOKEN"))
                }
            }
            done.signal()
        }
        done.wait()
    }

    /// How fast the real server answers for the songs in the saved queue. Prints no addresses or tokens.
    private static func probe(_ only: Set<String>) {
        setlinebuf(stdout)
        struct Saved: Decodable { struct Entry: Decodable { var track: Item }; var queue: [Entry] }
        struct Kept: Decodable { var addresses: [String: String] }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("\(AppInfo.folder)/queue.json")
        guard let saved = (try? Data(contentsOf: support)).flatMap({ try? JSONDecoder().decode(Saved.self, from: $0) }),
              let kept = (try? Data(contentsOf: AnswerCache.directory.appendingPathComponent("library.snapshot"))).flatMap({ try? JSONDecoder().decode(Kept.self, from: $0) }),
              let servers = Keychain.read("plexServers").flatMap({ try? JSONDecoder().decode([MusicServer].self, from: Data($0.utf8)) }) else { print("nothing saved"); return }
        let parts = servers.compactMap { server in kept.addresses[server.id].map { MergedClient.Part(client: server.client(at: $0), library: "", name: server.name) } }
        let client = MergedClient(parts: parts)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for (i, entry) in saved.queue.enumerated() where only.contains(String(i)) {
                guard let item = client.audioItem(for: entry.track, id: UUID()) else { continue }
                var request = URLRequest(url: item.url, timeoutInterval: 90)
                for (k, v) in item.headers { request.setValue(v, forHTTPHeaderField: k) }
                let began = Date()
                if CommandLine.arguments.contains("-play") {
                    // The player's own path: every route, then the decoder, through to the last sample.
                    let source = StreamSource(url: item.url, others: item.others, headers: item.headers, cacheName: nil)
                    do {
                        let decoder = try AudioDecoder(source: source, hint: item.fileName, rate: AudioPlayer.rate)
                        let opened = Date().timeIntervalSince(began)
                        let left = UnsafeMutablePointer<Float>.allocate(capacity: 4096), right = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
                        defer { left.deallocate(); right.deallocate() }
                        var frames = 0
                        while case let n = try decoder.decode(left, right, frames: 4096), n > 0 { frames += n }
                        print(i, entry.track.title.prefix(40), String(format: "opened after %.2fs, decoded %.1f of %.1f s", opened, Double(frames) / Double(AudioPlayer.rate), entry.track.seconds))
                    } catch { print(i, entry.track.title.prefix(40), "FAILED", error, source.progress, String(format: "after %.1fs", Date().timeIntervalSince(began))) }
                    source.cancel()
                    continue
                }
                do {
                    let (bytes, response) = try await URLSession(configuration: .ephemeral).bytes(for: request)
                    let header = Date().timeIntervalSince(began)
                    var first: TimeInterval?, n = 0
                    for try await _ in bytes { if first == nil { first = Date().timeIntervalSince(began) }; n += 1; if n >= 3_000_000 { break } }
                    let http = response as? HTTPURLResponse
                    if http?.statusCode != 200 || CommandLine.arguments.contains("-v") {
                        print("   whole:", await answer(item.url, item.headers))
                        print("   range:", await answer(item.url, item.headers, range: "bytes=0-9999"))
                        for other in item.others { print("   other way:", await answer(other, item.headers, range: "bytes=0-9999")) }
                        print("   conversion:", await answer(item.fallback, item.headers))
                    }
                    print(i, entry.track.title.prefix(34), "status", http?.statusCode ?? 0, "length", http?.expectedContentLength ?? 0, String(format: "header %.2fs first %.2fs 3MB %.2fs", header, first ?? -1, Date().timeIntervalSince(began)))
                } catch { print(i, entry.track.title.prefix(34), "failed after", String(format: "%.1fs", Date().timeIntervalSince(began)), (error as NSError).code) }
            }
            done.signal()
        }
        done.wait()
    }

    private static func answer(_ url: URL?, _ headers: [String: String], range: String? = nil) async -> String {
        guard let url else { return "bad url" }
        var r = URLRequest(url: url, timeoutInterval: 25); for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        if let range { r.setValue(range, forHTTPHeaderField: "Range") }
        guard let (bytes, response) = try? await URLSession(configuration: .ephemeral).bytes(for: r), let h = response as? HTTPURLResponse else { return "failed" }
        var data = Data()
        do { for try await b in bytes { data.append(b); if data.count >= 20_000 { break } } } catch {}
        let text = h.statusCode < 300 && !(h.value(forHTTPHeaderField: "Content-Type") ?? "").contains("json") ? "" : String(decoding: data.prefix(700), as: UTF8.self).replacingOccurrences(of: "\n", with: " ")
        return "\(h.statusCode) \(h.value(forHTTPHeaderField: "Content-Type") ?? "") \(data.count) B \(text)"
    }

    /// Decodes files or URLs completely, through the same network + decoder path the player uses.
    private static func decode(_ inputs: [String]) {
        var failed = false
        for input in inputs {
            guard let url = input.contains("://") ? URL(string: input) : nil else { print("Give http URLs"); continue }
            let source = StreamSource(url: url, headers: [:], cacheName: nil)
            let name = url.lastPathComponent.padding(toLength: 24, withPad: " ", startingAt: 0)
            do {
                let began = Date()
                let decoder = try AudioDecoder(source: source, hint: url.lastPathComponent, rate: AudioPlayer.rate)
                let left = UnsafeMutablePointer<Float>.allocate(capacity: 4096), right = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
                defer { left.deallocate(); right.deallocate() }
                var frames = 0, peak: Float = 0
                while case let n = try decoder.decode(left, right, frames: 4096), n > 0 {
                    frames += n
                    for i in 0..<n { peak = max(peak, abs(left[i]), abs(right[i])) }
                }
                let ok = peak > 0.01
                failed = failed || !ok
                print(String(format: "%@ %@ %-12@ %6d Hz %dch  %7.3fs decoded  peak %.2f  damaged %d  %.2fs", ok ? "✓" : "✗ silent", name, decoder.codec as NSString,
                             decoder.sampleRate, decoder.channels, Double(frames) / Double(AudioPlayer.rate), peak, decoder.damagedPackets, Date().timeIntervalSince(began)))
            } catch {
                failed = true
                print("✗ \(name) \(error)")
            }
        }
        exit(failed ? 1 : 0)
    }

    /// The mock server's songs tick at every full second: after seeking to x.5 the next tick must come 0.5 s later.
    private static func seek(_ inputs: [String]) {
        var failed = false
        for input in inputs {
            guard let url = URL(string: input) else { continue }
            let source = StreamSource(url: url, headers: [:], cacheName: nil)
            guard let decoder = try? AudioDecoder(source: source, hint: url.lastPathComponent, rate: AudioPlayer.rate) else { failed = true; print("✗ \(input)"); continue }
            var report = ""
            for target in [10.5, 3.5, 17.5] {
                _ = decoder.seek(target)
                var samples: [Float] = []
                var left = [Float](repeating: 0, count: 4096), right = left
                while samples.count < AudioPlayer.rate, let n = try? decoder.decode(&left, &right, frames: 4096), n > 0 { samples += left[0..<n] }
                // Second difference: the high tick stands out from the low chord.
                var tick: Int?
                for i in 2400..<max(samples.count, 2400) {
                    let bend: Float = samples[i] - 2 * samples[i - 1] + samples[i - 2]
                    if abs(bend) > 0.0036 { tick = i; break }
                }
                let error: Double? = tick.map { i in (Double(i) / Double(AudioPlayer.rate) - 0.5) * 1000 }
                if abs(error ?? 999) > 30 { failed = true }
                report += error.map { String(format: "%+7.1f ms", $0) } ?? "  no tick"
            }
            print(url.lastPathComponent.padding(toLength: 26, withPad: " ", startingAt: 0), report)
        }
        exit(failed ? 1 : 0)
    }

    /// Plays the last seconds of each song silently and checks that every song starts exactly when the one before ends.
    /// How soon songs start, and how often they stop: --start seconds url… with scripts/dev/slow-net.py. Each is played for that long.
    private static func start(_ seconds: Double, _ urls: [URL]) {
        setlinebuf(stdout)
        let player = AudioPlayer()
        player.volume = 0
        Task { @MainActor in
            // The library has asked the server for something a moment ago.
            _ = try? await HTTP.data("GET", URL(string: "/ping", relativeTo: urls[0])!.absoluteURL, headers: [:])
            for url in urls {
                var waits: [Double] = [], since: Double?, note = "", first: Double?
                player.onEvent = { event in
                    let now = CACurrentMediaTime()
                    switch event {
                    case .stalled(let on): if on { since = now } else if let from = since { since = nil; if first != nil { waits.append(now - from) } }
                    case .started, .ended: break
                    default: note = " \(event)"
                    }
                }
                let began = CACurrentMediaTime()
                player.load(AudioItem(id: UUID(), url: url, headers: [:], fileName: url.lastPathComponent, cacheName: nil, fallback: nil), play: true)
                while CACurrentMediaTime() - began < 60, player.position < 0.01 { try? await Task.sleep(for: .milliseconds(5)) }
                first = CACurrentMediaTime() - began
                try? await Task.sleep(for: .seconds(seconds))
                if let from = since { waits.append(CACurrentMediaTime() - from) }
                print(String(format: "%@  started after %.2f s, heard %.1f of %.0f s, stopped %d times for %.1f s%@", url.lastPathComponent, first!, player.position, seconds, waits.count, waits.reduce(0, +), note))
            }
            exit(0)
        }
        RunLoop.main.run()
    }

    private static func player(_ inputs: [String]) {
        setlinebuf(stdout)
        let player = AudioPlayer()
        player.volume = 0
        let items = inputs.filter { $0.contains("://") }.compactMap(URL.init(string:)).map { AudioItem(id: UUID(), url: $0, headers: [:], fileName: $0.lastPathComponent, cacheName: nil, fallback: nil) }
        let names = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.url.lastPathComponent) })
        func after(_ id: UUID) -> AudioItem? { items.firstIndex { $0.id == id }.flatMap { $0 + 1 < items.count ? items[$0 + 1] : nil } }
        let began = Date()
        func log(_ text: String) { print(String(format: "%7.2fs  ", Date().timeIntervalSince(began)) + text) }
        player.onEvent = { event in
            switch event {
            case .started(let id, let details, let duration):
                log("started \(names[id]!) at \(String(format: "%.2f", player.position)) of \(String(format: "%.2f", duration)) (\(details.codec))")
                player.setNext(after(id))
            case .ended: log("ended"); exit(0)
            case .stalled(let on): log(on ? "waiting…" : "…running")
            case .connectionLost(let id): log("connection lost: \(names[id]!)"); exit(1)
            case .unplayable(let id): log("unplayable: \(names[id]!)"); exit(1)
            case .refused(let id): log("refused: \(names[id]!)"); exit(1)
            case .silenced: log("the sound device is taken"); exit(1)
            }
        }
        player.log = { text in DispatchQueue.main.async { log(text) } }
        player.load(items[0], at: 20, play: true, next: after(items[0].id))
        RunLoop.main.run()
    }

    private static func wav(_ out: Clip, to path: String) {
        var data = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + out.count * 4)); data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(2)); put(UInt32(48000)); put(UInt32(192000)); put(UInt16(4)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(UInt32(out.count * 4))
        for i in 0..<out.count { put(Int16(max(-1, min(1, out.left[i])) * 32767)); put(Int16(max(-1, min(1, out.right[i])) * 32767)) }
        try? data.write(to: URL(fileURLWithPath: path))
    }

    private actor AsyncGate {
        private var free: Int, waiting: [CheckedContinuation<Void, Never>] = []
        init(_ n: Int) { free = n }
        func enter() async { if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } } }
        func leave() { if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() } }
    }

    /// Converted downloads from the real server, several at once: --convert downloads.json count atonce own|shared. Prints no addresses or tokens.
    private static func convert(_ args: [String]) {
        setlinebuf(stdout)
        struct Saved: Decodable { struct Song: Decodable { var track: Item; var kbps: Int?; var problem: String? }; var songs: [String: Song] }
        struct Kept: Decodable { var addresses: [String: String] }
        guard let saved = (try? Data(contentsOf: URL(fileURLWithPath: args[2]))).flatMap({ try? JSONDecoder().decode(Saved.self, from: $0) }),
              let kept = (try? Data(contentsOf: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("\(AppInfo.folder)/Library/library.snapshot"))).flatMap({ try? JSONDecoder().decode(Kept.self, from: $0) }),
              let servers = Keychain.read("plexServers").flatMap({ try? JSONDecoder().decode([MusicServer].self, from: Data($0.utf8)) }) else { print("nothing saved"); return }
        let client = MergedClient(parts: servers.compactMap { server in kept.addresses[server.id].map { MergedClient.Part(client: server.client(at: $0), library: "", name: server.name) } })
        let songs = saved.songs.values.filter { $0.problem != nil && $0.kbps != nil }.sorted { $0.track.ratingKey < $1.track.ratingKey }.prefix(Int(args[3])!)
        let config = URLSessionConfiguration.ephemeral; config.httpMaximumConnectionsPerHost = Int(args[4])!
        let gate = AsyncGate(Int(args[4])!); let session = URLSession(configuration: config), done = DispatchSemaphore(value: 0), own = args[5] == "own"
        Task.detached {
            await withTaskGroup(of: String.self) { group in
                for (i, song) in songs.enumerated() {
                    group.addTask {
                        guard let item = client.audioItem(for: song.track, id: UUID()), let url = client.convertedURL(for: song.track, kbps: song.kbps!) else { return "\(i) no address" }
                        var extra: [String: String] = [:]
                        var text = url.absoluteString
                        if args.count > 6 { for pair in args[6].split(separator: ",") { let ab = pair.components(separatedBy: ">"); text = text.replacingOccurrences(of: ab[0], with: ab[1].replacingOccurrences(of: "UUID", with: UUID().uuidString)) } }
                        var request = URLRequest(url: URL(string: text)!, timeoutInterval: 120)
                        if args.count > 7 { for pair in args[7].split(separator: ",") { let ab = pair.components(separatedBy: "="); extra[ab[0]] = ab[1] } }
                        for (k, v) in item.headers.merging(extra, uniquingKeysWith: { $1 }) { request.setValue(v, forHTTPHeaderField: k) }
                        if own { request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Plex-Session-Identifier"); request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Plex-Client-Identifier") }
                        await gate.enter(); defer { Task { await gate.leave() } }
                        let began = Date()
                        do {
                            let (file, response) = try await session.download(for: request)
                            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0, http = response as? HTTPURLResponse
                            let wanted = Double(song.kbps!) * 125 * song.track.seconds
                            if http?.statusCode != 200 { print("   ", url.path, url.query()?.components(separatedBy: "&").filter { !$0.contains("oken") }.joined(separator: " ") ?? "", "→", (try? String(contentsOf: file, encoding: .utf8))?.prefix(300) ?? "") }
                            return String(format: "%d status %d, %@, %.1f MB of %.1f, %.1f s", i, http?.statusCode ?? 0, http?.mimeType ?? "", Double(size) / 1e6, wanted / 1e6, Date().timeIntervalSince(began))
                        } catch { return String(format: "%d FAILED after %.1f s: %@ (%d)", i, Date().timeIntervalSince(began), error.localizedDescription, (error as NSError).code) }
                    }
                }
                for await line in group { print(line) }
            }
            done.signal()
        }
        done.wait()
    }

    /// What the saved library answers to some searches, and how fast: --search "beetles" "dark sid of the mon"
    private static func search(_ queries: [String]) {
        struct Saved: Decodable { var artists: [Item]?; var albums: [Item]?; var playlists: [Item]? }
        let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("\(AppInfo.folder)/Library/library.snapshot")
        guard let saved = (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(Saved.self, from: $0) }) else { print("nothing saved"); return }
        let began = Date(), index = NameIndex((saved.artists ?? []) + (saved.albums ?? []) + (saved.playlists ?? []))
        print(index.count, "names,", String(format: "%.0f ms to prepare", Date().timeIntervalSince(began) * 1000))
        for query in queries {
            let began = Date(), found = index.matches(query)
            print(String(format: "%5.1f ms", Date().timeIntervalSince(began) * 1000), query, "→", found.count, found.prefix(4).map { String(format: "%@ “%@” %.2f", $0.item.kind.rawValue, $0.item.title, $0.score) }.joined(separator: ", "))
        }
    }

    /// Does a click on the page take the keyboard away from the search field?
    @MainActor private static func testClicks() async {
        try? await Task.sleep(for: .seconds(2))
        guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) ?? NSApp.windows.first else { print("no window"); return }
        func field(_ view: NSView) -> NSTextField? { (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? view.subviews.lazy.compactMap(field).first }
        guard let search = window.contentView?.superview.flatMap(field) else { print("no search field"); return }
        for (name, place) in [("page", CGPoint(x: 620, y: 200)), ("song", CGPoint(x: 560, y: 420)), ("sidebar", CGPoint(x: 90, y: 60)), ("play bar", CGPoint(x: 500, y: 30))] {
            window.makeFirstResponder(search)
            try? await Task.sleep(for: .milliseconds(300))
            let before = window.firstResponder is NSText
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
            }
            try? await Task.sleep(for: .milliseconds(500))
            print(name, before ? "typing" : "not typing", "→", window.firstResponder is NSText ? "STILL TYPING" : "closed")
        }
    }

    /// Plays one file silently and mixes into others by hand, after a few seconds each: --blend out.wav a b c…
    private static func blend(_ args: [String]) {
        setlinebuf(stdout)
        final class Tape: @unchecked Sendable { let lock = NSLock(); var all: [Float] = []; func add(_ p: UnsafePointer<Float>, _ n: Int) { lock.withLock { all.append(contentsOf: UnsafeBufferPointer(start: p, count: n)) } } }
        let player = AudioPlayer(), tape = Tape()
        player.volume = 0
        let items = args.dropFirst(3).map { AudioItem(id: UUID(), url: URL(string: $0)!, headers: [:], fileName: "track", cacheName: nil) }
        player.log = { print("  " + $0) }
        player.onEvent = { event in
            if case .started(let id, let details, let length) = event { print(String(format: "  now song %d, %@, %.0f s, at %.2f of the recording, %.2f in the song", items.firstIndex { $0.id == id }! + 1, details.codec, length, Double(tape.lock.withLock { tape.all.count }) / 48000, player.position)) }
            else { print("  \(event)") }
        }
        player.load(items[0], at: 70, play: true)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2)); player.record { tape.add($0, $1) }
            for item in items.dropFirst() {
                try? await Task.sleep(for: .seconds(4)); print("press"); player.blend(into: item) { print("✗ not possible") }
                try? await Task.sleep(for: .seconds(20))
            }
            let all = tape.lock.withLock { tape.all }
            var quiet = 0, longest = 0, jump: Float = 0, jumpAt = 0
            for i in 1..<all.count { if all[i] == 0 { quiet += 1; longest = max(longest, quiet) } else { quiet = 0 }; let d = abs(all[i] - all[i - 1]); if d > jump { jump = d; jumpAt = i } }
            print(String(format: "longest silence %.1f ms, biggest step %.2f at %.2f s", Double(longest) / 48, jump, Double(jumpAt) / 48000))
            let ear = Ear(Clip(left: all, right: all))
            print("levels", stride(from: 0, to: all.count, by: 48000).map { String(format: "%.0f", 20 * log10(max(ear.level(Double($0), Double($0 + 48000)), 0.001))) }.joined(separator: " "))
            wav(Clip(left: all, right: all), to: args[2]); exit(0)
        }
        RunLoop.main.run()
    }

    /// Mixes the end of one file into the start of another (URLs) and writes the result as a WAV: --mix from to out.wav [auto|crossfade]
    private static func mix(_ args: [String]) {
        let left = UnsafeMutablePointer<Float>.allocate(capacity: 4096), right = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
        func load(_ text: String, end: Bool) -> Clip {
            var clip = Clip()
            guard let url = URL(string: text), let decoder = try? AudioDecoder(source: StreamSource(url: url, headers: [:], cacheName: nil), hint: "track", rate: AudioPlayer.rate) else { return clip }
            if end { _ = decoder.seek(max(0, decoder.duration - Transition.auto.reach)) }
            while end || clip.count < AudioPlayer.rate * 60, let n = try? decoder.decode(left, right, frames: 4096), n > 0 { clip.append(left, right, n) }
            return clip
        }
        let a = load(args[2], end: true), b = load(args[3], end: false)
        let began = Date()
        for (name, clip) in [("end", a), ("start", b)] {
            if let beat = Ear(clip).beats(name == "end" ? max(0, clip.count - AudioPlayer.rate * 30)..<clip.count : 0..<min(clip.count, AudioPlayer.rate * 24)) { print(name, String(format: "%.1f bpm, strength %.2f%@", beat.bpm, beat.strength, beat.steady ? "" : String(format: ", followed, %.0f ms uneven", beat.wobble * 1000))) }
        }
        guard let mix = Mixer.join(a, b, args.count > 5 ? Transition(rawValue: args[5]) ?? .auto : .auto) else { print("no mix", Mixer.why); exit(1) }
        print(Mixer.why.isEmpty ? "" : "(stopped at \(Mixer.why))", mix.kind, String(format: "from %.2f of %.2f s, %.2f s long, next continues at %.2f s, worked %.2f s", Double(mix.from) / 48000, Double(a.count) / 48000, Double(mix.audio.count) / 48000, Double(mix.resume) / 48000, Date().timeIntervalSince(began)))
        var out = a[max(0, mix.from - 8 * 48000)..<mix.from]
        out.append(mix.audio.left, mix.audio.right, mix.audio.count)
        let silent = try! AudioDecoder(source: StreamSource(url: URL(string: args[3])!, headers: [:], cacheName: nil), hint: "track", rate: AudioPlayer.rate)
        _ = silent.seek(Double(b.count) / 48000)
        let reader = SongReader(silent, head: b, mix: mix)
        for _ in 0..<160 { if let n = try? reader.read(left, right, frames: 4096), n > 0 { out.append(left, right, n) } }
        // How even it gets across: loudness per second around the change, compared with the usual.
        let ear = Ear(out)
        print("levels", stride(from: 0, to: min(out.count, 48000 * 45), by: 48000).map { String(format: "%.0f", 20 * log10(max(ear.level(Double($0), Double($0 + 48000)), 0.001))) }.joined(separator: " "))
        wav(out, to: args[4])
    }

    /// Takes the first 21 seconds of a cached file apart: --stems url out.wav. Compares the result with the normal decoder.
    private static func stems(_ args: [String]) {
        #if canImport(CoreAI)
        guard #available(macOS 27, *) else { return }
        setlinebuf(stdout)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let url = URL(string: args[2])!, name = "stemtest|" + args[2]
                let source = StreamSource(url: url, headers: [:], cacheName: name)
                let plain = try AudioDecoder(source: source, hint: "track", rate: AudioPlayer.rate)
                while !AudioCache.has(name) { usleep(50_000) }
                let stems = Stems(AudioItem(id: UUID(), url: url, headers: [:], fileName: "track", cacheName: name))
                let t0 = Date(); try stems.fill(); let t1 = Date()
                let separator = try await Separator(args.contains("ane") ? .neuralEngine : .gpu); print(String(format: "fill %.2f s, model %.2f s", t1.timeIntervalSince(t0), Date().timeIntervalSince(t1)))
                if args.contains("quick") {
                    let t2 = Date(), quick = try await QuickSeparator(); print(String(format: "quick model %.2f s", Date().timeIntervalSince(t2)))
                    for piece in 8..<14 { let began = Date(); try await stems.separate(piece, with: quick, .quick); print(String(format: "quick piece %d: %.2f s", piece, Date().timeIntervalSince(began))) }
                }
                for piece in 8..<(args.contains("only") ? 8 : 14) { let began = Date(); try await stems.separate(piece, with: separator, .fine); print(String(format: "piece %d: %.2f s", piece, Date().timeIntervalSince(began))) }
                let from = 60.0, count = AudioPlayer.rate * 12
                func read(_ decoder: any SongDecoder) throws -> Clip {
                    _ = decoder.seek(from)
                    let l = UnsafeMutablePointer<Float>.allocate(capacity: 4096), r = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
                    defer { l.deallocate(); r.deallocate() }
                    var clip = Clip()
                    while clip.count < count, case let n = try decoder.decode(l, r, frames: 4096), n > 0 { clip.append(l, r, n, voices: decoder.voices) }
                    return clip[0..<min(count, clip.count)]
                }
                func compare(_ a: Clip, _ b: Clip) -> (Double, Double) {
                    var ab = 0.0, aa = 0.0, bb = 0.0
                    for i in 0..<min(a.count, b.count) { let x = Double(a.left[i]), y = Double(b.left[i]); ab += x * y; aa += x * x; bb += y * y }
                    return (ab / (aa * bb).squareRoot(), 10 * log10(bb / aa))
                }
                let original = try read(plain)
                // Kept on disk and read back, it has to be the very same.
                if args.contains("save") {
                    for piece in 0..<200 where stems.missing(from: 0, .fine) != nil { if let next = stems.missing(from: 0, .fine) { try await stems.separate(next, with: separator, .fine) }; _ = piece }
                    let t2 = Date(); try SavedVoices.save(stems); let t3 = Date()
                    let again = Stems(stems.item); try again.fill(); let t4 = Date()
                    let a = try read(StemDecoder(stems) { true }!).settled(voice: 0), b = try read(StemDecoder(again) { true }!).settled(voice: 0)
                    print(String(format: "saved in %.2f s, %.1f MB, back in %.2f s, finished: %@, same: %@", t3.timeIntervalSince(t2), Double(SavedVoices.size(name)) / 1e6, t4.timeIntervalSince(t3), "\(again.isFinished)", "\(a.left == b.left && a.right == b.right)"))
                }
                let whole = try read(StemDecoder(stems) { true }!)
                let without = whole.settled(voice: 0)
                print("all voices: same as the original %.5f, loudness %+.2f dB".replacingOccurrences(of: "%.5f", with: String(format: "%.5f", compare(original, whole).0)).replacingOccurrences(of: "%+.2f", with: String(format: "%+.2f", compare(original, whole).1)))
                print(String(format: "no voices: %.3f like the original, loudness %+.2f dB", compare(original, without).0, compare(original, without).1))
                wav(without, to: args[3])
            } catch { print("failed:", error) }
            done.signal()
        }
        while done.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        #endif
    }

    private static func lookup(_ args: [String]) {
        let track = TrackInfo(title: args[2], artist: args[3], album: args.count > 5 ? args[5] : "", duration: args.count > 4 ? Double(args[4]) ?? 0 : 0, bundle: nil)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            if let lyrics = await LyricsProvider.shared.lyrics(for: track, bypassCache: true) {
                print("\(lyrics.sourceName): \(lyrics.lines.count) lines, by word: \(lyrics.hasWordTiming), duet: \(lyrics.hasDuet), instrumental: \(lyrics.instrumental)")
            } else { print("No lyrics") }
            done.signal()
        }
        done.wait()
    }
}

/// How far apart the pictures on the screen were.
private final class Ticks: NSObject {
    private var began = 0.0, last = 0.0, gaps: [(at: Double, long: Double)] = []
    func start() { began = CACurrentMediaTime(); last = began; gaps = []; places = []; work = [] }
    /// Where a page is scrolled to, at every picture.
    var place: (() -> Double)?
    var step: (() -> Void)?
    func count(within: Double) -> Int { gaps.filter { $0.at < within }.count }
    private var places: [(at: Double, y: Double)] = [], work: [Double] = []
    /// What this thread has really worked, however busy the Mac is with other things.
    private static var worked: Double { var t = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return Double(t.tv_sec) * 1000 + Double(t.tv_nsec) / 1e6 }
    var moving: String {
        let steps = zip(places.dropFirst(), places).map { (at: $0.at - began, long: ($0.at - $1.at) * 1000, y: $0.y - $1.y) }
        guard let first = steps.firstIndex(where: { abs($0.y) > 0.4 }), let last = steps.lastIndex(where: { abs($0.y) > 0.4 }) else { return "nothing moved" }
        let way = steps[first...last]
        // How much the speed jumps from one picture to the next, against the fastest.
        let speeds = way.map { $0.y / max($0.long, 1) }, top = speeds.map(abs).max() ?? 1
        let jumps = zip(speeds.dropFirst(), speeds).map { abs($0 - $1) / top }
        let cost = work[last + 1] - work[first]
        return String(format: "work %.0f ms, ", cost) + String(format: "%d pictures from %.2f to %.2f s, longest %.0f ms, still ones %d, speed jumps worst %.0f %% mean %.0f %%", way.count, way.first!.at, way.last!.at, way.map(\.long).max() ?? 0, way.filter { abs($0.y) < 0.05 }.count, (jumps.max() ?? 0) * 100, jumps.reduce(0, +) / Double(max(jumps.count, 1)) * 100)
            + "  [" + way.map { String(format: "%.0f", $0.y) }.joined(separator: " ") + "]"
    }
    @objc func tick(_ link: CADisplayLink) { step?(); let now = CACurrentMediaTime(); if let place { places.append((now, place())); work.append(Self.worked) }; gaps.append((last - began, now - last)); last = now }
    var told: String {
        let slow = gaps.filter { $0.long > 0.022 }
        return "\(gaps.count) pictures, worst \(Int((gaps.map(\.long).max() ?? 0) * 1000)) ms, late: " + slow.map { "\(Int($0.long * 1000)) ms at \(Int($0.at * 1000))" }.joined(separator: ", ")
    }
}
#endif
