#if canImport(Sparkle)
import AppKit
import Combine
import Sparkle
import SwiftUI

/// Finds and installs newer versions from GitHub, with Sparkle. A build without a feed has no updater, and shows nothing about one.
@MainActor
final class Updater: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = Updater()

    private var controller: SPUStandardUpdaterController?
    private var watching: Set<AnyCancellable> = []

    @Published private(set) var available: String? {
        didSet { AppSettings.nav.dots = available == nil ? [] : ["about"] }
    }
    @Published private(set) var lastCheck: Date?
    @Published private(set) var problem: String?
    @Published private(set) var isChecking = false

    /// Whether this copy can update itself at all.
    var isThere: Bool { controller != nil }

    private override init() {
        super.init()
        let info = Bundle.main.infoDictionary ?? [:]
        guard !AppInfo.isDemo, info["SUFeedURL"] is String, info["SUPublicEDKey"] is String else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        lastCheck = controller.updater.lastUpdateCheckDate
        // Sparkle's own window has the same switches: the settings follow them.
        for path in [\SPUUpdater.automaticallyChecksForUpdates, \.automaticallyDownloadsUpdates] {
            controller.updater.publisher(for: path).receive(on: RunLoop.main).sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &watching)
        }
    }

    var checksByItself: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { objectWillChange.send(); controller?.updater.automaticallyChecksForUpdates = newValue }
    }
    private var installsByItself: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set { objectWillChange.send(); controller?.updater.automaticallyDownloadsUpdates = newValue }
    }

    func check() {
        guard let controller else { return }
        problem = nil; isChecking = true
        controller.checkForUpdates(nil)
    }

    /// What the card in About shows.
    var card: PartUpdates? {
        guard isThere else { return nil }
        return PartUpdates(available: available, lastChecked: lastCheck, problem: problem, isChecking: isChecking,
            automatic: Binding { self.checksByItself } set: { self.checksByItself = $0 },
            installs: Binding { self.installsByItself } set: { self.installsByItself = $0 }) { self.check() }
    }

    // MARK: What Sparkle tells, always on the main thread

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        MainActor.assumeIsolated { available = version; isChecking = false }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        MainActor.assumeIsolated { available = nil; isChecking = false }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        let date = updater.lastUpdateCheckDate, code = (error as NSError?)?.code
        // Nothing newer, or somebody chose to wait: neither is a problem.
        let isProblem = code != nil && ![Int(SUError.noUpdateError.rawValue), Int(SUError.installationCanceledError.rawValue), Int(SUError.installationAuthorizeLaterError.rawValue)].contains(code!)
        MainActor.assumeIsolated {
            lastCheck = date; isChecking = false
            problem = isProblem ? say("The last check didn’t work. Maybe there was no connection.") : nil
        }
    }
}

struct UpdateCommand: View {
    @ObservedObject private var updater = Updater.shared
    var body: some View { if updater.isThere { Button("Check for Updates…") { updater.check() }.disabled(updater.isChecking) } }
}

/// About with the card for updates, which changes while it looks.
struct AboutWithUpdates: View {
    let page: String
    @ObservedObject private var updater = Updater.shared
    var body: some View { PartAbout(AppInfo.about, page: page, updates: updater.card) }
}
#endif
