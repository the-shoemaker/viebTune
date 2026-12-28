#if !STORE
import SwiftUI
import WebKit

/// Lidarr's address in a small browser, for whatever is in front of it: Cloudflare Access's sign-in, or its check
/// that you're a person. Once Lidarr itself answers, the pass the browser was given is kept for the app's own requests.
struct LidarrSignIn: View {
    @Environment(\.dismiss) private var dismiss
    private var lidarr: Lidarr { .shared }
    @State private var phase = Phase.signing
    @State private var loading = 0.0
    @State private var reload = 0
    /// Where the page really is. Sign-in pages ask for passwords, so it's never Lidarr's name in place of theirs.
    @State private var host = ""

    /// The browser's own cookies, apart from everything else.
    fileprivate static let store = UUID(uuidString: "6E0B7C54-3A0D-4C57-9B0B-6C1B6E1F5A11")!
    static func forget() { Task { @MainActor in try? await WKWebsiteDataStore.remove(forIdentifier: store) } }

    enum Phase: Equatable { case signing, checking, stillBlocked }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign In to Reach Lidarr").font(.headline)
                    Text(host.isEmpty ? URL(string: lidarr.address)?.host ?? lidarr.address : host).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Reload", systemImage: "arrow.clockwise") { reload += 1 }.labelStyle(.iconOnly).help("Load the page again")
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
            ProgressView(value: loading).progressViewStyle(.linear).opacity(loading > 0 && loading < 1 ? 1 : 0).frame(height: 2)
            page
        }
        .frame(width: 560, height: 700)
        #else
        NavigationStack {
            page
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(host.isEmpty ? URL(string: lidarr.address)?.host ?? "Lidarr" : host)
                .navigationBarTitleDisplayMode(.inline).partSoftTop()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { Button("Reload", systemImage: "arrow.clockwise") { reload += 1 } }
                }
                .overlay(alignment: .top) { ProgressView(value: loading).progressViewStyle(.linear).opacity(loading > 0 && loading < 1 ? 1 : 0) }
        }
        #endif
    }

    @ViewBuilder private var page: some View {
        if let url = URL(string: lidarr.address) {
            GateWeb(url: url, reload: reload, loading: $loading, host: $host) { cookies, agent in
                guard phase == .signing else { return }
                phase = .checking
                Task {
                    await lidarr.signedIn(cookies: cookies, agent: agent)
                    if lidarr.state == .needsSignIn { phase = .stillBlocked } else { dismiss() }
                }
            }
            .overlay(alignment: .bottom) { banner }
        }
    }

    @ViewBuilder private var banner: some View {
        switch phase {
        case .signing: EmptyView()
        case .checking:
            Label { Text("You’re through. Connecting…") } icon: { ProgressView().controlSize(.small) }
                .padding(.horizontal, 16).padding(.vertical, 10).background(.regularMaterial, in: .capsule).padding(16)
        case .stillBlocked:
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Lidarr is still blocked. Sign in again, or try a service token.").font(.callout)
                Button("Try Again") { phase = .signing; reload += 1 }
            }
            .padding(.horizontal, 16).padding(.vertical, 10).background(.regularMaterial, in: .capsule).padding(16)
        }
    }
}

/// Watches where the page goes. Back at Lidarr's own address, with no sign-in page in between, it's done.
private struct GateWeb {
    let url: URL
    let reload: Int
    @Binding var loading: Double
    @Binding var host: String
    let through: (_ cookies: String, _ agent: String) -> Void

    /// Some sign-in pages, Google's among them, refuse anything that doesn't look like Safari.
    /// Safari's version follows the system's, as on a real device.
    static var safari: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(os.majorVersion).\(os.minorVersion)"
        #if os(macOS)
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Safari/605.1.15"
        #else
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad; CPU OS" : "iPhone; CPU iPhone OS"
        return "Mozilla/5.0 (\(device) \(os.majorVersion)_\(os.minorVersion) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Mobile/15E148 Safari/604.1"
        #endif
    }

    @MainActor final class Watcher: NSObject, WKNavigationDelegate, WKUIDelegate {
        let url: URL
        var through: (String, String) -> Void
        var loading: Binding<Double>, host: Binding<String>
        var reloaded = 0
        private var watch: NSKeyValueObservation?, place: NSKeyValueObservation?
        init(url: URL, through: @escaping (String, String) -> Void, loading: Binding<Double>, host: Binding<String>) { self.url = url; self.through = through; self.loading = loading; self.host = host }

        func observe(_ view: WKWebView) {
            watch = view.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                let value = view.estimatedProgress
                Task { @MainActor in self?.loading.wrappedValue = value }
            }
            place = view.observe(\.url, options: [.new]) { [weak self] view, _ in
                let name = view.url?.host ?? ""
                Task { @MainActor in if !name.isEmpty { self?.host.wrappedValue = name } }
            }
        }

        /// Pages that open a window of their own (some sign-ins do) open here instead.
        func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil { view.load(action.request) }
            return nil
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { look(view) }

        func look(_ view: WKWebView) {
            guard let now = view.url, now.host == url.host, !now.path.hasPrefix("/cdn-cgi/") else { return }
            let host = url.host ?? ""
            Task { @MainActor in
                let cookies = await view.configuration.websiteDataStore.httpCookieStore.allCookies()
                // Cloudflare's own pass, and Lidarr's or anything else that came with this address.
                let mine = cookies.filter { cookie in
                    let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                    return host == domain || host.hasSuffix("." + domain)
                }
                // Cloudflare's "Just a moment…" check sits at the same address. It reloads the page once it's happy.
                let title = (try? await view.evaluateJavaScript("document.title")) as? String ?? ""
                let passed = mine.contains { ["CF_Authorization", "cf_clearance"].contains($0.name) }
                let checking = ["just a moment", "cloudflare", "attention required"].contains { title.localizedCaseInsensitiveContains($0) }
                guard passed || !checking else { return }
                through(mine.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), view.customUserAgent ?? GateWeb.safari)
            }
        }
    }

    @MainActor func make(_ watcher: Watcher) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Kept between times, so the next sign-in may only take a click.
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: LidarrSignIn.store)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.customUserAgent = Self.safari
        view.navigationDelegate = watcher
        view.uiDelegate = watcher
        view.allowsBackForwardNavigationGestures = true
        watcher.observe(view)
        view.load(URLRequest(url: url))
        return view
    }

    @MainActor func update(_ view: WKWebView, _ watcher: Watcher) {
        watcher.through = through
        if reload != watcher.reloaded { watcher.reloaded = reload; view.load(URLRequest(url: url)) }
    }
}

#if os(macOS)
extension GateWeb: NSViewRepresentable {
    func makeCoordinator() -> Watcher { Watcher(url: url, through: through, loading: $loading, host: $host) }
    func makeNSView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) { update(view, context.coordinator) }
}
#else
extension GateWeb: UIViewRepresentable {
    func makeCoordinator() -> Watcher { Watcher(url: url, through: through, loading: $loading, host: $host) }
    func makeUIView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) { update(view, context.coordinator) }
}
#endif
#endif
