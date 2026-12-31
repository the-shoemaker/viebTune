import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct WatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchDelegate
    @Environment(\.scenePhase) private var phase

    init() {
        // What's sensible with little room, little memory and headphones. Everything here can still be changed in the settings.
        UserDefaults.standard.register(defaults: ["volume": 1.0, "audioCacheGB": 1.0, "preloadCount": 2, "downloadQuality": Quality.medium.rawValue, "evenVolume": false])
        Keychain.openWhileLocked()
    }

    var body: some Scene {
        WindowGroup { RootView() }
            .onChange(of: phase) {
                delegate.moved(phase)
                if phase == .active { Connection.shared.look(); LibraryStore.shared.lookForNews() }
                if phase == .background { Player.shared.save(); Downloads.shared.finishSaving() }
            }
    }
}

final class WatchDelegate: NSObject, WKApplicationDelegate {
    private var isBehind = false

    func applicationDidFinishLaunching() {
        PhoneLink.shared.start()
        Storage.tidyLater()
        watchPlaying()
    }

    /// Music played in the background keeps the app awake, and downloads go on beside it. Once it stops, the system takes over.
    func moved(_ phase: ScenePhase) {
        isBehind = phase == .background
        settle()
    }
    private func settle() {
        Shrinker.isGentle = isBehind
        Downloads.shared.isNear(!isBehind || Player.shared.isPlaying)
    }
    private func watchPlaying() {
        withObservationTracking { _ = Player.shared.isPlaying } onChange: { Task { @MainActor [weak self] in self?.settle(); self?.watchPlaying() } }
    }

    /// The system wakes the app when downloads have arrived, or the iPhone has something to say.
    func handle(_ tasks: Set<WKRefreshBackgroundTask>) {
        for task in tasks {
            switch task {
            case let task as WKURLSessionRefreshBackgroundTask where task.sessionIdentifier == Transfers.identifier:
                let before = Transfers.woken
                Transfers.woken = { before?(); task.setTaskCompletedWithSnapshot(false) }
                LibraryStore.shared.start()
            case let task as WKWatchConnectivityRefreshBackgroundTask:
                LibraryStore.shared.start()
                Task {
                    // Until everything has been handed over, but never so long that the system loses its patience.
                    for _ in 0..<20 { try? await Task.sleep(for: .milliseconds(500)); if !WCSession.default.hasContentPending, !PhoneLink.shared.isBusy { break } }
                    task.setTaskCompletedWithSnapshot(false)
                }
            default: task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}

struct RootView: View {
    @Bindable private var nav = Navigator.shared
    private var store: LibraryStore { .shared }

    var body: some View {
        Group {
            if store.isOpen {
                NavigationStack(path: $nav.path) { HomePage().navigationDestination(for: Page.self) { PageView(page: $0) } }
            } else { WelcomePage() }
        }
        .animation(.smooth(duration: 0.3), value: store.isOpen)
        .sheet(item: Bindable(nav).acting) { subject in NavigationStack { ActionsPage(subject: subject) } }
        .overlay(alignment: .bottom) { Notice() }
        .onAppear {
            store.start(); PhoneLink.shared.settle()
            #if DEV
            Tour.start()
            #endif
        }
    }
}

struct PageView: View {
    let page: Page
    var body: some View {
        switch page {
        case .item(let item): ItemPage(item: item).id(item.id)
        case .list(let list): ListPage(list: list)
        case .player: PlayerPage()
        case .queue: QueuePage()
        case .lyrics: LyricsPage()
        case .more: MorePage()
        case .output: OutputPage()
        case .sleep: SleepPage()
        case .addToPlaylist(let songs): AddPage(songs: songs)
        case .search: SearchPage()
        case .settings: SettingsPage()
        case .storage: StoragePage()
        }
    }
}

/// A short message at the bottom. A tap sends it away.
struct Notice: View {
    @Bindable private var store = LibraryStore.shared

    var body: some View {
        ZStack {
            if let text = store.notice {
                Button { store.notice = nil } label: {
                    Text(text).font(.footnote.weight(.medium)).multilineTextAlignment(.center).lineLimit(5).minimumScaleFactor(0.85)
                        .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .background(.black.opacity(0.35), in: .rect(cornerRadius: 18, style: .continuous))
                .glassEffect(.regular, in: .rect(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(text)
                .task(id: text) {
                    AccessibilityNotification.Announcement(text).post()
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { store.notice = nil }
                }
            }
        }
        .animation(.smooth(duration: 0.3), value: store.notice)
    }
}
