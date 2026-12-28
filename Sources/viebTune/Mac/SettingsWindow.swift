import AppKit
import SwiftUI

/// The window with the settings. The window itself is in Parts/PartSettings.swift.
@MainActor
enum SettingsWindow {
    /// Opens the library's window, or brings it to the front. SwiftUI has that window, so its root view leaves the way here.
    static var openLibrary: () -> Void = {} {
        didSet { AppSettings.leave = { action in openLibrary(); action() } }
    }
    private static let own = PartWindow(title: say("\(AppInfo.name) Settings"), nav: AppSettings.nav) { SettingsView() }
    static var window: NSWindow? { own.window }

    /// `page`: the one to open. Nil: where you were last.
    static func show(_ page: String? = nil) { own.show(page) }
}

private struct SettingsView: View {
    @AppStorage("look") private var look = Look.system
    @AppStorage("accent") private var accent = Accent.neutral

    var body: some View {
        SettingsPages()
            .overlay(alignment: .bottom) { Notice().padding(.bottom, -84) }
            // Its own window, so it has to be told. Otherwise everything turns blue once it's in front.
            .tint(accent.color)
            // For every window, also the welcome and the questions.
            .onChange(of: look, initial: true) { NSApp.appearance = look.appearance }
    }
}

extension Look {
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        }
    }
}
