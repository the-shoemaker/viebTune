import SwiftUI

/// Small taps you can feel: on the Mac's trackpad while a finger is on it, and on iPhone.
@MainActor
enum Haptics {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }

    /// Passing a position: a slot in the queue, a star, the end of a slider.
    static func tick() {
        // Passing many at once feels like a buzz, not like steps.
        // One that comes too early is felt a little later instead of never.
        let wait = lastTick + 0.045 - ProcessInfo.processInfo.systemUptime
        guard wait > 0 else { return tickNow() }
        guard !isTickWaiting else { return }
        isTickWaiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { isTickWaiting = false; tickNow() }
    }
    private static func tickNow() {
        lastTick = ProcessInfo.processInfo.systemUptime
        #if os(macOS)
        // The stronger one: the trackpad's "alignment" is hardly felt while the finger moves.
        play(.levelChange)
        #else
        play(.alignment)
        #endif
    }
    private static var isTickWaiting = false
    private static var lastTick: TimeInterval = 0
    /// Picking something up, or pulling far enough for an action.
    static func lift() { play(.levelChange) }
    /// Putting it down, or a change that worked.
    static func drop() { play(.generic) }

    #if os(macOS)
    private static func play(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
    /// Buttons click by themselves on a Mac.
    static func tap() {}
    #else
    private enum Pattern { case alignment, levelChange, generic }
    private static let selection = UISelectionFeedbackGenerator()
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)

    private static func play(_ pattern: Pattern) {
        guard enabled else { return }
        switch pattern {
        case .alignment: selection.selectionChanged(); selection.prepare()
        case .levelChange: medium.impactOccurred(); selection.prepare()
        case .generic: soft.impactOccurred()
        }
    }
    /// Pressing something that opens a page or starts music: always the same, wherever it is. So the navigator and the player do it, not each button.
    /// A button that does it too is still felt once.
    static func tap() {
        let now = ProcessInfo.processInfo.systemUptime
        guard enabled, now - lastTap > 0.1 else { return }
        lastTap = now
        light.impactOccurred(intensity: 0.7)
    }
    private static var lastTap: TimeInterval = 0
    #endif
}
