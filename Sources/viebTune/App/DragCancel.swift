import SwiftUI
#if os(macOS)
import Carbon.HIToolbox
#endif

/// What's being dragged somewhere else in its list right now, so that Escape can put it back where it was.
@MainActor final class DragCancel {
    static let shared = DragCancel()
    private var cancel: (() -> Void)?
    #if os(macOS)
    private var key: EventHotKeyRef?
    private var listens = false
    #endif

    func began(_ cancel: @escaping () -> Void) {
        self.cancel = cancel
        #if os(macOS)
        listen()
        #endif
    }

    func ended() {
        cancel = nil
        #if os(macOS)
        if let key { UnregisterEventHotKey(key) }
        key = nil
        #endif
    }

    #if DEV
    /// The key itself needs a hand or a permission.
    func pretendEscape() { escape() }
    #endif

    private func escape() {
        let cancel = cancel
        ended()
        cancel?()
    }

    #if os(macOS)
    /// While the mouse is down, no key press reaches the app, and fetching one ends the drag. So Escape is a shortcut of the system's
    /// for as long as something is held: that one does arrive, and needs no permission.
    private func listen() {
        if !listens {
            listens = true
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, _, _ in
                MainActor.assumeIsolated { DragCancel.shared.escape() }
                return noErr
            }, 1, &kind, nil, nil)
        }
        guard key == nil else { return }
        // In tests another key, so nothing else on the Mac notices.
        let other = AppInfo.isDemo ? UserDefaults.standard.integer(forKey: "putBackKey") : 0
        RegisterEventHotKey(other > 0 ? UInt32(other) : UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x5654_5043, id: 1), GetEventDispatcherTarget(), 0, &key)
    }
    #endif
}
