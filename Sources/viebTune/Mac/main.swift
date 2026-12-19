import AppKit
import SwiftUI

if DevTools.run(CommandLine.arguments) { exit(0) }
PlayerApp.main()

struct PlayerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("viebTune", id: "main") { RootView() }
            .defaultSize(width: 1240, height: 800)
            .windowToolbarStyle(.unified)
            .commands { PlayerCommands() }
        Settings { SettingsView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keys: Any?
    private var clicks: Any?
    private let scrolling = ScrollStart()
    private let edge = SidebarEdge()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        if AppInfo.isDemo { NSApp.setActivationPolicy(.accessory); NSApp.windows.forEach { $0.orderBack(nil) } }
        scrolling.watch(); edge.watch()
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

    func applicationDidBecomeActive(_ notification: Notification) { LibraryStore.shared.lookForNews() }

    func applicationWillTerminate(_ notification: Notification) {
        Player.shared.pause()
        Player.shared.save()
        Player.finishSaving()
    }
}

struct PlayerCommands: Commands {
    private var player: Player { .shared }
    private var nav: Navigator { .shared }
    private var back: Int { Extras.shared.skipBack > 0 ? Extras.shared.skipBack : 10 }
    private var ahead: Int { Extras.shared.skipAhead > 0 ? Extras.shared.skipAhead : 10 }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Playlist…") { nav.prompt = .newPlaylist([]) }.keyboardShortcut("n")
        }
        CommandMenu("Controls") {
            Button(player.isPlaying ? "Pause" : "Play") { player.toggle() }.keyboardShortcut("p")
            Button("Next") { player.next() }.keyboardShortcut(.rightArrow)
            Button("Previous") { player.previous() }.keyboardShortcut(.leftArrow)
            Divider()
            Button("Skip Ahead \(ahead) Seconds") { player.skip(by: Double(ahead)) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Skip Back \(back) Seconds") { player.skip(by: -Double(back)) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Divider()
            Button("Volume Up") { player.muted = false; player.volume = min(1, player.volume + 0.06) }.keyboardShortcut(.upArrow)
            Button("Volume Down") { player.volume = max(0, player.volume - 0.06) }.keyboardShortcut(.downArrow)
            Divider()
            Button("Karaoke") { if KaraokeModel.shared.state == .ready { Karaoke.shared.toggle() } else { nav.showStage(true); LibraryStore.shared.notice = "The microphone button beside the queue sets up karaoke." } }.keyboardShortcut("k")
            Button("Shuffle") { player.toggleShuffle() }.keyboardShortcut("s")
            Button("Repeat") { player.cycleRepeat() }.keyboardShortcut("r")
        }
        CommandGroup(after: .sidebar) {
            Button("Lyrics") { nav.toggleLyrics() }.keyboardShortcut("l")
            Button("Queue") { nav.toggleQueue() }.keyboardShortcut("u", modifiers: [.command, .option])
            Button("Full Player") { nav.showStage(!nav.stage) }.keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Back") { nav.back() }.keyboardShortcut("[")
            Button("Reload Library") { LibraryStore.shared.reload() }.keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
        }
    }
}
