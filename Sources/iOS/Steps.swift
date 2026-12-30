#if !STORE
import UIKit

/// Notes what happens when, going from page to page: only on this device, in Caches/steps.txt, the last few hundred lines.
/// For finding out why something is slow on a phone and not in the simulator. Never part of the App Store's version.
@MainActor private enum Steps {
    static var lines: [String] = []
    static var saving: Task<Void, Never>?
    static let watch = Watch()
    static let file = URL.cachesDirectory.appending(path: "steps.txt")

    /// Pictures that came late: the app was busy.
    @MainActor final class Watch: NSObject {
        private var link: CADisplayLink?
        private var last = 0.0, until = 0.0
        func go() {
            until = CACurrentMediaTime() + 3
            guard link == nil else { return }
            last = CACurrentMediaTime()
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }
        @objc private func tick() {
            let now = CACurrentMediaTime()
            if now - last > 0.07 { note("busy for \(Int((now - last) * 1000)) ms") }
            last = now
            if now > until { link?.invalidate(); link = nil }
        }
    }

    static func note(_ text: String) {
        let now = CACurrentMediaTime()
        NSLog("BACK %d %@", Int(now * 1000) % 1_000_000, text)
        lines.append("\(Int(now * 1000) % 10_000_000) \(text)")
        if lines.count > 6000 { lines.removeFirst(100) }
        guard saving == nil else { return }
        saving = Task {
            try? await Task.sleep(for: .seconds(1.5))
            saving = nil
            try? (["\(AppInfo.version), iOS \(UIDevice.current.systemVersion), saved \(Date.now)"] + lines).joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        }
    }
}
/// For films of the simulator (-filmDot YES): it only records a picture when enough has changed, and leaves out the last ones of a movement.
/// A dot at the very top that's different every time makes it take them all.
@MainActor final class FilmDot: NSObject {
    static let shared = FilmDot()
    private var window: UIWindow?
    private var link: CADisplayLink?
    func start() {
        guard UserDefaults.standard.bool(forKey: "filmDot"), window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let new = UIWindow(windowScene: scene)
        new.frame = CGRect(x: scene.screen.bounds.midX - 40, y: 0, width: 80, height: 40); new.windowLevel = .alert + 1; new.isUserInteractionEnabled = false; new.isHidden = false
        window = new
        link = CADisplayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common)
    }
    @objc private func tick() { window?.backgroundColor = window?.backgroundColor == .white ? .black : .white }
}

@MainActor func trace(_ text: String) { Steps.note(text); Steps.watch.go() }
#endif
