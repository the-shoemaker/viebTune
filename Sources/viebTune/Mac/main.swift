import AppKit
import SwiftUI

if DevTools.run(CommandLine.arguments) { exit(0) }
PlayerApp.main()

struct PlayerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    init() { _ = AppScreens.usedBefore }

    var body: some Scene {
        Window("viebTune", id: "main") { RootView() }
            .defaultSize(width: 1240, height: 800)
            .windowToolbarStyle(.unified)
            .commands { SidebarCommands(); PlayerCommands() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keys: Any?
    private var clicks: Any?
    private let scrolling = ScrollStart()
    private let edge = SidebarEdge()
    private let fullBar = FullScreenBar()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        if AppInfo.isDemo { NSApp.setActivationPolicy(.accessory); NSApp.windows.forEach { $0.orderBack(nil) } }
        scrolling.watch(); edge.watch()
        #if DEV
        if AppInfo.env["VIEBTUNE_GREYBAR"] == nil { fullBar.watch() } // to see it the way it was
        #else
        fullBar.watch()
        #endif
        MenuBarPlayer.shared.update()
        Storage.tidyLater()
        #if canImport(Sparkle)
        _ = Updater.shared // before the welcome, which asks about it
        #endif
        AppScreens.welcome()
        // A click anywhere else leaves the text field, so space works for the player again.
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if let window = event.window, window.attachedSheet == nil, let editor = window.firstResponder as? NSText {
                let field = (editor.delegate as? NSView) ?? editor
                if !field.convert(field.bounds, to: nil).insetBy(dx: -24, dy: -8).contains(event.locationInWindow) { window.makeFirstResponder(nil) }
            }
            return event
        }
        // Space plays and pauses, unless you're typing. A menu shortcut would steal it from text fields.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty, !(event.window?.firstResponder is NSText) else { return event }
            switch event.keyCode {
            case 49:
                // In the settings, in a dialog, or with a button chosen by the keyboard, space is for that.
                let elsewhere = MainActor.assumeIsolated {
                    guard let window = event.window else { return false }
                    return window.identifier?.rawValue.hasPrefix("main") != true || window.attachedSheet != nil || window.sheetParent != nil
                        || (NSApp.isFullKeyboardAccessEnabled && window.firstResponder !== window)
                }
                if elsewhere { return event }
                MainActor.assumeIsolated { if !event.isARepeat { Player.shared.toggle() } }
                return nil
            case 125, 126:
                // ↑ / ↓ step through the lyrics in the full player.
                let handled = MainActor.assumeIsolated {
                    guard Navigator.shared.stage else { return false }
                    LyricsSession.shared.stepLine(event.keyCode == 125 ? 1 : -1)
                    return true
                }
                return handled ? nil : event
            case 53:
                let handled = MainActor.assumeIsolated {
                    guard Navigator.shared.stage, event.window?.attachedSheet == nil else { return false }
                    Navigator.shared.showStage(false)
                    return true
                }
                return handled ? nil : event
            default: return event
            }
        }
    }

    /// Music keeps playing with the window closed; clicking the Dock icon brings it back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidResignActive(_ notification: Notification) { SettingsSync.shared.leaving() }
    func applicationDidBecomeActive(_ notification: Notification) { LibraryStore.shared.lookForNews(); SettingsSync.shared.look(); AppScreens.shared.check() }

    func applicationWillTerminate(_ notification: Notification) {
        Player.shared.pause()
        Player.shared.save()
        Player.finishSaving()
        Downloads.shared.finishSaving()
    }
}

struct PlayerCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    private var player: Player { .shared }
    private var nav: Navigator { .shared }
    private var back: Int { Extras.shared.skipBack > 0 ? Extras.shared.skipBack : 10 }
    private var ahead: Int { Extras.shared.skipAhead > 0 ? Extras.shared.skipAhead : 10 }

    /// Brings the window with the music to the front. While a dialog is open in it, nothing happens behind that.
    private func inMain(_ run: () -> Void) {
        guard LibraryStore.shared.isOpen, NSApp.keyWindow?.sheetParent == nil, NSApp.keyWindow?.attachedSheet == nil else { return }
        openWindow(id: "main")
        run()
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About \(AppInfo.name)") { SettingsWindow.show("about") }
            #if canImport(Sparkle)
            UpdateCommand()
            #endif
        }
        CommandGroup(replacing: .appSettings) { Button("Settings…") { SettingsWindow.show() }.keyboardShortcut(",") }
        CommandGroup(replacing: .newItem) {
            Button("New Playlist…") { openWindow(id: "main"); nav.prompt = .newPlaylist([]) }.keyboardShortcut("n").disabled(!LibraryStore.shared.canEdit)
            Button("New Smart Playlist…") { openWindow(id: "main"); nav.playlistSheet = .newSmart(SmartRules(), name: "") }.keyboardShortcut("n", modifiers: [.command, .option]).disabled(!LibraryStore.shared.canEdit)
            Button("New Playlist Folder…") { openWindow(id: "main"); nav.prompt = .newFolder(nil) }.disabled(!LibraryStore.shared.isOpen)
            Divider()
            Button("Import…") { openWindow(id: "main"); nav.playlistSheet = .importing }.disabled(!LibraryStore.shared.canEdit)
            Button("Export Library…") { openWindow(id: "main"); nav.playlistSheet = .export(nil) }.disabled(!LibraryStore.shared.canEdit)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Find") { inMain { nav.searchHere() } }.keyboardShortcut("f")
            Button("Search Everything") { inMain { nav.searchEverything() } }.keyboardShortcut("f", modifiers: [.command, .shift])
        }
        CommandMenu("Go") {
            Button("Back") { nav.back() }.keyboardShortcut("[")
            Divider()
            ForEach(Array(SidebarLayout.shared.numbered.enumerated()), id: \.element.id) { i, entry in
                Button(entry.title) { inMain { if nav.info != nil { nav.hideInfo() }; SidebarLayout.shared.press(entry) } }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
        }
        CommandMenu("Controls") {
            Button(player.isPlaying ? "Pause" : "Play") { player.toggle() }.keyboardShortcut("p")
            Button("Next") { player.next() }.keyboardShortcut(.rightArrow)
            Button("Previous") { player.previous() }.keyboardShortcut(.leftArrow)
            Divider()
            Button("Skip Ahead \(ahead) Seconds") { player.skip(by: Double(ahead)) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Skip Back \(back) Seconds") { player.skip(by: -Double(back)) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Divider()
            Button("Volume Up") { withAnimation(.smooth(duration: 0.16)) { player.muted = false; player.volume = min(1, player.volume + 0.06) } }.keyboardShortcut(.upArrow)
            Button("Volume Down") { withAnimation(.smooth(duration: 0.16)) { player.volume = max(0, player.volume - 0.06) } }.keyboardShortcut(.downArrow)
            Divider()
            Button("Karaoke") { if KaraokeModel.shared.state == .ready { Karaoke.shared.toggle() } else { nav.showStage(true); LibraryStore.shared.notice = say("The microphone button beside the queue sets up karaoke.") } }.keyboardShortcut("k")
            Button("Shuffle") { player.toggleShuffle() }.keyboardShortcut("s")
            Button("Repeat") { player.cycleRepeat() }.keyboardShortcut("r")
            Divider()
            Button("Song Info") { if nav.info == nil, let track = player.track { openWindow(id: "main"); nav.showInfo(track) } else { nav.hideInfo() } }.keyboardShortcut("i").disabled(player.track == nil)
        }
        CommandGroup(after: .sidebar) {
            Button("Lyrics") { nav.toggleLyrics() }.keyboardShortcut("l")
            Button("Queue") { nav.toggleQueue() }.keyboardShortcut("u", modifiers: [.command, .option])
            Button("Full Player") { nav.showStage(!nav.stage) }.keyboardShortcut("f", modifiers: [.command, .option])
            Button("Reload Library") { Task { await LibraryStore.shared.loadAgain() } }.keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
        }
    }
}
