import SwiftUI

/// "Find in Playlist": narrows down the page you're on. A small magnifying glass at the top that opens into a field.
struct FindInPage: ViewModifier {
    @Binding var text: String
    let prompt: String
    @Environment(\.isTopPage) private var isTop
    @Environment(\.pageID) private var page
    @State private var id = UUID()
    #if os(iOS)
    @State private var isOpen = false
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        // The field itself is in the title bar, which belongs to all pages together.
        content
            .onChange(of: isTop, initial: true) { _, top in
                if top { Navigator.shared.finder = Finder(id: id, page: page, prompt: prompt, text: $text) } else { close() }
            }
            .onDisappear(perform: close)
        #else
        // With glass of its own. When a page opens, the system's turns the old page's buttons into the new ones, and now and then that left ours empty until touched.
        content.toolbar {
            ToolbarItem(placement: .topBarTrailing) { FindButton(text: $text, isOpen: $isOpen, prompt: prompt) }.sharedBackgroundVisibility(.hidden)
        }
        .onAppear { if AppInfo.isDemo, let wanted = AppInfo.env["VIEBTUNE_FIND"] { isOpen = true; text = wanted } }
        #endif
    }

    #if os(macOS)
    private func close() { if Navigator.shared.finder?.id == id { Navigator.shared.finder = nil } }
    #endif
}

#if os(iOS)
private struct FindButton: View {
    @Binding var text: String
    @Binding var isOpen: Bool
    let prompt: String
    @FocusState private var focused: Bool
    /// The room it takes in the bar. The bar centres what it holds and doesn't animate its size: so the room is there at once when opening,
    /// and goes only once the glass has shrunk back, which keeps the right end in its place while the glass grows and shrinks to the left.
    @State private var room = false
    private static let open: CGFloat = 232, closed: CGFloat = 44

    var body: some View {
        HStack(spacing: 6) {
            Button(action: open) {
                Image(systemName: "magnifyingglass").font(.scaled(size: isOpen ? 13 : 18, weight: .medium)).foregroundStyle(isOpen ? .secondary : .primary)
                    .frame(width: isOpen ? 16 : 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).keyboardShortcut("f").accessibilityLabel(prompt).accessibilityHidden(isOpen)
            if isOpen {
                TextField(prompt, text: $text).textFieldStyle(.plain).focused($focused).autocorrectionDisabled().submitLabel(.done).textInputAutocapitalization(.never)
                    .onAppear { focused = true }.transition(.opacity)
                Button { text = ""; close() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Close").transition(.opacity)
            }
        }
        .padding(.horizontal, isOpen ? 12 : 0)
        .frame(width: isOpen ? Self.open : Self.closed, height: 44, alignment: .leading)
        .clipShape(.capsule)
        .glassEffect(.regular.interactive(), in: .capsule)
        .frame(width: room || isOpen ? Self.open : Self.closed, alignment: .trailing)
        // Opened from elsewhere (a shortcut, the demo): the room comes along without a glide.
        .onChange(of: isOpen) { _, now in if now, !room { withTransaction(Transaction(animation: nil)) { room = true } } }
        // Left empty, it makes itself small again.
        .onChange(of: focused) { _, now in if !now, text.isEmpty { close() } }
        // For recording the opening and closing in the simulator, where nothing can be tapped.
        .task {
            guard AppInfo.isDemo, AppInfo.env["VIEBTUNE_SHOW"]?.contains("findtap") == true else { return }
            try? await Task.sleep(for: .seconds(3)); open()
            try? await Task.sleep(for: .seconds(1.5)); close()
        }
    }

    private func open() {
        // ⌘F with the player over the page.
        if Navigator.shared.stage { return Navigator.shared.searchEverything() }
        Haptics.tap()
        withTransaction(Transaction(animation: nil)) { room = true }
        withAnimation(.smooth(duration: 0.3)) { isOpen = true }
    }
    private func close() {
        focused = false
        withAnimation(.smooth(duration: 0.25)) { isOpen = false } completion: { if !isOpen { room = false } }
    }
}
#endif

/// A page that still has to load: its search button is there from the start, instead of popping up with the content.
struct Findable<Content: View>: View {
    let prompt: String
    @ViewBuilder let content: Content
    @State private var text = ""
    var body: some View { content.environment(\.found, text).modifier(FindInPage(text: $text, prompt: prompt)) }
}
extension EnvironmentValues {
    /// What's being looked for on this page.
    @Entry var found = ""
}

/// `page`: where it belongs. A page that's leaving only says goodbye once it has faded away; its search button goes before that.
struct Finder: Identifiable { let id: UUID; let page: String; let prompt: String; let text: Binding<String> }

struct FindField: View {
    let finder: Finder
    @State private var isOpen = false
    @FocusState private var focused: Bool

    #if os(macOS)
    private let width: CGFloat = 180, side: CGFloat = 35.5
    #else
    private let width: CGFloat = 210, side: CGFloat = 36
    #endif

    var body: some View {
        HStack(spacing: 6) {
            Button(action: open) { Image(systemName: "magnifyingglass").font(.scaled(size: isOpen ? 13 : 16, weight: .medium)).frame(width: isOpen ? nil : side, height: side).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(isOpen ? .secondary : .primary)
                .help("\(finder.prompt) (⌘F)").accessibilityLabel(finder.prompt)
            if isOpen {
                TextField(finder.prompt, text: finder.text).textFieldStyle(.plain).focused($focused).autocorrectionDisabled()
                    .onAppear { focused = true }
                    #if os(macOS)
                    .background { TakesFocus(calls: Navigator.shared.findCalls) }
                    // Esc empties it and stays in it. Once it's empty, Esc leaves it, and it makes itself small again.
                    .onExitCommand { if finder.text.wrappedValue.isEmpty { close() } else { finder.text.wrappedValue = "" } }
                    #else
                    .submitLabel(.done).textInputAutocapitalization(.never)
                    #endif
                Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Close")
            }
        }
        .padding(.horizontal, isOpen ? 10 : 0)
        .frame(width: isOpen ? width : side)
        .onAppear { if AppInfo.isDemo, let text = AppInfo.env["VIEBTUNE_FIND"] { isOpen = true; finder.text.wrappedValue = text } }
        #if os(macOS)
        .onChange(of: Navigator.shared.findCalls) { open() }
        // On to the search for everything: left empty, this one goes.
        .onChange(of: Navigator.shared.searchCalls) { if finder.text.wrappedValue.isEmpty { withAnimation(.smooth(duration: 0.25)) { isOpen = false } } }
        #endif
        // Left empty, it makes itself small again.
        .onChange(of: focused) { _, now in if !now, finder.text.wrappedValue.isEmpty { withAnimation(.smooth(duration: 0.25)) { isOpen = false } } }
    }

    private func open() {
        withAnimation(.smooth(duration: 0.25)) { isOpen = true }
        focused = true
    }
    private func close() {
        focused = false
        #if os(macOS)
        // At once, not only when the field has shrunk away.
        if let window = NSApp.currentEvent?.window ?? NSApp.keyWindow, window.firstResponder is NSTextView { window.makeFirstResponder(nil) }
        #endif
        withAnimation(.smooth(duration: 0.25)) { finder.text.wrappedValue = ""; isOpen = false }
    }
}

/// Where the songs would be if any matched.
struct NothingFound: View {
    let text: String
    var body: some View { Text("Nothing here matches “\(text)”.").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 40) }
}

extension EnvironmentValues {
    /// False for pages waiting behind the one you see.
    @Entry var isTopPage = true
    /// Which of the open pages this is.
    @Entry var pageID = ""
    /// Nothing lies over this page: its rows can be swiped.
    @Entry var isInFront = true
}

extension Array where Element == Item {
    /// Every word has to appear somewhere in the title, artist or album. `known` is what the whole page has in common, so finding it says nothing.
    func found(by text: String, fuzzy: Bool = true, known: [String?] = []) -> [Item] {
        let words = text.split(separator: " ")
        guard !words.isEmpty else { return self }
        let exact = filter { item in
            let all = ([item.title] + [item.artistName, item.albumName].filter { !known.contains($0) }).joined(separator: " ")
            return words.allSatisfy { all.localizedStandardContains($0) }
        }
        // Nothing spelled like that: what comes close, in the order of the page.
        guard fuzzy, exact.isEmpty, text.count > 3 else { return exact }
        let close = Set(NameIndex(self).find(text).map(\.id))
        return filter { close.contains($0.id) }
    }
}

#if os(macOS)
import AppKit

/// In the title bar SwiftUI often doesn't move the cursor into a field that has only just appeared. This asks the window itself, until it's there.
private struct TakesFocus: NSViewRepresentable {
    /// Another one than before: it's open already and should get the keyboard back.
    let calls: Int
    final class Probe: NSView {
        var calls: Int?
        private var tries: Task<Void, Never>?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            focus()
        }
        func focus() {
            tries?.cancel()
            guard window != nil else { return }
            tries = Task { [weak self] in
                for _ in 0..<12 {
                    guard let self, let window, !Task.isCancelled else { return }
                    if let field {
                        if let editor = window.firstResponder as? NSTextView, editor.delegate === field { return }
                        window.makeFirstResponder(field)
                    }
                    try? await Task.sleep(for: .milliseconds(30))
                }
            }
        }
        /// The closest text field around this.
        private var field: NSTextField? {
            var around = superview
            for _ in 0..<6 { if let found = around.flatMap(Self.search) { return found }; around = around?.superview }
            return nil
        }
        private static func search(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for child in view.subviews { if let found = search(child) { return found } }
            return nil
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        if let before = view.calls, before != calls { view.focus() }
        view.calls = calls
    }
}
#endif
