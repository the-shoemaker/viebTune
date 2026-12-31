import SwiftUI

struct RootView: View {
    @AppStorage("look") private var look = Look.system
    @AppStorage("accent") private var accent = Accent.neutral
    @Environment(\.openWindow) private var openWindow
    @Bindable private var nav = Navigator.shared
    private var store: LibraryStore { .shared }

    var body: some View {
        Group {
            if store.isOpen { main } else { WelcomeView().frame(minWidth: 820, minHeight: 520).transition(.opacity) }
        }
        .tint(accent.color)
        .animation(.smooth(duration: 0.45), value: store.isOpen)
        .preferredColorScheme(store.isOpen ? look.scheme : .dark)
        .onChange(of: look, initial: true) { NSApp.appearance = look.appearance }
        .overlay(alignment: .bottom) { if !store.isOpen { Notice() } }
        .modifier(Prompts())
        .onOpenURL { Remote.open($0) }
        .onAppear { store.start(); SettingsWindow.openLibrary = { [openWindow] in openWindow(id: "main") } }
    }

    private var main: some View {
        NavigationSplitView(columnVisibility: $nav.columns) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 190, ideal: SidebarEdge.usual, max: 320)
        } detail: {
            // The smallest size belongs here. Around both, the page would be cut off while the sidebar slides open.
            Detail().frame(minWidth: 620, minHeight: 520)
        }
    }
}

/// The pages beside the sidebar, with one play bar and one side panel for all of them.
/// Not a NavigationStack: that swaps pages without any animation on the Mac and covers whatever is around it.
private struct Detail: View {
    @Namespace private var space
    @State private var width: CGFloat = 900
    private var nav: Navigator { .shared }

    /// From one page to the next. A spring looks finished as soon, but goes on for another half second by less than a pixel, and all of that time
    /// the window is too busy to scroll smoothly. For the same reason only the page on top slides: the one behind just fades.
    private static let turning = Animation.timingCurve(0.2, 0.1, 0.15, 1, duration: 0.4)
    private struct Room: Equatable { let page: Bool, stage: Bool }
    private struct Opened: Identifiable { let id: String; let route: Route? }
    /// Pages you came through stay alive behind the current one, with their scroll position.
    private var pages: [Opened] {
        let isSearch = !nav.search.trimmingCharacters(in: .whitespaces).isEmpty
        return zip(nav.pageIDs, [isSearch ? nil : nav.section ?? .home] + nav.path.map(Optional.some)).map { Opened(id: $0, route: $1) }
    }

    @ViewBuilder private func page(_ route: Route?) -> some View {
        if let route { PageView(route: route) } else { SearchPage(text: nav.search.trimmingCharacters(in: .whitespaces)) }
    }

    var body: some View {
        let stage = nav.stage, pages = pages, open = nav.panel != .none
        let title = nav.flight ?? (stage, nav.panel)
        let shift: CGFloat = Platform.reduceMotion ? 0 : 22
        // The panel takes room from what's beside it as long as enough is left. Otherwise it lies over it.
        let panel = SidePanelView.width, left = width - panel, room = Room(page: left >= 600, stage: left >= 270)
        ZStack(alignment: .trailing) {
            ZStack {
                ForEach(Array(pages.enumerated()), id: \.element.id) { i, opened in
                    let isTop = i == pages.count - 1
                    page(opened.route)
                        .environment(\.isTopPage, isTop)
                        .environment(\.pageID, opened.id)
                        .environment(\.isInFront, isTop && !stage)
                        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(isTop ? 1 : 0)
                        .overlay { SwipeBackShade(isTop: isTop) }
                        .allowsHitTesting(isTop && !stage)
                        .accessibilityHidden(!isTop)
                        .transition(.opacity.combined(with: .modifier(active: Slide(x: i == 0 ? 0 : shift).ignoredByLayout(), identity: Slide(x: 0).ignoredByLayout())))
                }
            }
            .animation(Self.turning, value: pages.map(\.id))
            .contentShape(BesideSidebar())
            .overlay { CoverFlightLayer() }
            .overlay(alignment: .leading) { SwipeBackSign() }
            .scrollEdgeEffectStyle(.soft, for: .all)
            // What passes behind the play bar fades away slowly. Its glass would show every hard edge.
            .overlay(alignment: .bottom) {
                LinearGradient(stops: (0...10).map { i in let x = Double(i) / 10; return .init(color: Color(nsColor: .windowBackgroundColor).opacity(x * x * (3 - 2 * x) * 0.96), location: x) }, startPoint: .top, endPoint: .bottom)
                    .frame(height: PlayerBar.height + 46).padding(.bottom, -PlayerBar.height)
                    .padding(.leading, -420)
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: PlayerBar.height) }
            .accessibilityHidden(stage)
            .padding(.trailing, open && room.page ? panel : 0)
            // On top on its way out as well. Without the numbers, the system puts what leaves behind the page, and that would jump out in front.
            if stage { Stage(space: space).padding(.trailing, open && room.stage ? panel : 0).transition(.opacity).zIndex(1) }
            if open {
                SidePanelView(space: space, underBar: !stage && !room.page)
                    .frame(width: panel)
                    .background { Color(nsColor: .windowBackgroundColor).ignoresSafeArea() }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                    .zIndex(2)
            }
        }
        // Over the middle of the player, wherever the sidebar and the panel leave it.
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) { Notice(lift: 0).padding(.horizontal, 16); SelectionBar() }
                // In the big player above its buttons.
                .padding(.bottom, stage ? 158 : PlayerBar.height + 12).padding(.trailing, open && (stage ? room.stage : room.page) ? panel : 0)
        }
        .overlay(alignment: .bottom) { if !stage { PlayerBar(space: space, total: width, inset: open && room.page ? panel : 0).transition(.opacity) } }
        .overlay { TravellingCover(space: space, wide: width - (open && room.stage ? panel : 0) > 760) }
        .animation(Navigator.panelMotion, value: room)
        // Whatever a page would like to have: it never makes itself wider than the window.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle("")
        .toolbar {
            // Always there, so it can fade instead of popping in.
            ToolbarItem(placement: .navigation) { BackButton(shown: !nav.path.isEmpty && !stage) }.sharedBackgroundVisibility(.hidden)
            // Real toolbar buttons: macOS keeps clicks in the title bar from reaching anything else.
            if !title.stage, let finder = nav.finder, finder.page == pages.last?.id { ToolbarItem(placement: .primaryAction) { FindField(finder: finder).id(finder.id) }; ToolbarSpacer(.fixed, placement: .primaryAction) }
            // On Home: what's new, a real toolbar button with the system's glass, as in GlassFin.
            if !title.stage, title.panel == .none, nav.path.isEmpty, nav.section == .home { ToolbarItem(placement: .primaryAction) { ActivityBell() } }
            // The same buttons beside a page and in the big player: they stay where they are and as large as they are when one becomes the other.
            if title.stage || title.panel != .none {
                ToolbarItem(placement: .primaryAction) { PanelTools(stage: title.stage, roomy: width > 340 + PanelTools.lyrics + 250) }.sharedBackgroundVisibility(.hidden)
            }
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}

private struct LyricsTools: View {
    private var nav: Navigator { .shared }
    var body: some View {
        let stage = nav.stage
        LyricsMenu().help("Size, timing and source of the lyrics")
        Button { nav.moveLyrics(beside: stage) } label: {
            Label(stage ? "Show Lyrics Beside" : "Show Lyrics Full Size", systemImage: stage ? "sidebar.trailing" : "arrow.up.left.and.arrow.down.right").contentTransition(.symbolEffect(.replace.offUp))
        }
        .animation(.smooth(duration: 0.3), value: stage)
        .help(stage ? "Move the lyrics to the side" : "Show the lyrics full size")
        Button("Close", systemImage: "xmark") { nav.toggleLyrics() }.help("Close the lyrics")
    }
}

/// The buttons for the lyrics and the queue. One toolbar item for all of it, whose parts slide and fade:
/// the toolbar puts new items in place at once, while the panel below still slides in.
private struct PanelTools: View {
    static let lyrics: CGFloat = 106
    let stage: Bool
    /// Whether both fit next to each other.
    let roomy: Bool
    private var nav: Navigator { .shared }
    private let whole: CGFloat = 328

    var body: some View {
        // Beside the queue they only fit once the title bar has made room, after the way to the big player.
        let queue = nav.panel == .queue, words = queue ? nav.stage && stage && roomy : nav.stage || nav.panel == .lyrics
        // Beside a page as wide as the panel below, so nothing has to move when the lyrics become the queue. In the big player there's room for both.
        let room = whole + (stage && roomy ? 14 + Self.lyrics : 0)
        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                QueueTabs()
                Spacer(minLength: 0)
                Pill {
                    QueueButtons()
                    Button("Close", systemImage: "xmark") { nav.toggleQueue() }.help("Close the queue")
                }
                .animation(.smooth(duration: 0.28), value: Player.shared.undoable == nil)
            }
            .frame(width: whole)
            .opacity(queue ? 1 : 0)
            .offset(x: queue ? 0 : stage ? whole : 40)
            .allowsHitTesting(queue).accessibilityHidden(!queue)
            // Comes and goes where it is, and only glides when the queue opens beside it.
            if words {
                Pill { LyricsTools() }
                    .offset(x: queue ? -(whole + 14) : 0)
                    .transition(.opacity)
            }
        }
        .frame(width: room, height: 36, alignment: .trailing)
        // Keeps the buttons before it off the edge of the page.
        .padding(.leading, stage ? 0 : 12)
        .animation(Platform.reduceMotion ? .easeOut(duration: 0.15) : Navigator.panelMotion, value: queue)
        .animation(.smooth(duration: 0.25), value: words)
    }

    private struct Pill<Content: View>: View {
        @ViewBuilder var content: Content
        var body: some View {
            HStack(spacing: 0) {
                Group(subviews: content) { parts in
                    ForEach(parts) { $0.frame(width: 33, height: 36).contentShape(Rectangle()) }
                }
            }
            .menuStyle(.button).buttonStyle(Plain()).labelStyle(.iconOnly).menuIndicator(.hidden)
            .font(.system(size: 14))
            .padding(.horizontal, 3)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    private struct Plain: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
        private struct Face: View {
            let configuration: Configuration
            @State private var hovering = false
            var body: some View {
                configuration.label.frame(width: 33, height: 36)
                    .background { Circle().fill(.primary.opacity(hovering ? 0.1 : 0)).padding(2) }
                    .contentShape(Rectangle()).opacity(configuration.isPressed ? 0.5 : 0.85)
                    .onHover { hovering = $0 }.animation(.easeOut(duration: 0.15), value: hovering)
            }
        }
    }
}

/// Moves a page without its layout noticing. Otherwise the shelves make room for the sidebar anew on the way and end up scrolled.
private struct Slide: GeometryEffect {
    var x: CGFloat
    var animatableData: CGFloat { get { x } set { x = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

/// Covers pass under the sidebar, but there they can't be hovered or clicked.
private struct BesideSidebar: Shape {
    func path(in rect: CGRect) -> Path { Path(CGRect(x: rect.minX, y: rect.minY - 300, width: rect.width + 600, height: rect.height + 600)) }
}

/// The opening panel's animation would squash the tabs on their way in. They only fade, once the panel is under them.
private struct ArrivesWhole: ViewModifier {
    @State private var here = false
    func body(content: Content) -> some View {
        content.transaction { if !here { $0.animation = nil } }
            .geometryGroup()
            .opacity(here ? 1 : 0)
            .task { try? await Task.sleep(for: .milliseconds(340)); withAnimation(.easeOut(duration: 0.2)) { here = true } }
    }
}

private struct BackButton: View {
    let shown: Bool
    var body: some View {
        Button { Haptics.tap(); Navigator.shared.back() } label: {
            Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .opacity(shown ? 1 : 0)
        .scaleEffect(shown ? 1 : 0.6)
        .offset(x: shown ? 0 : 10)
        // Not a spring: every picture of it has the toolbar laid out anew, long after anyone could see it move.
        .animation(.timingCurve(0.2, 0.1, 0.15, 1, duration: 0.36), value: shown)
        .disabled(!shown)
        .accessibilityHidden(!shown)
        .help("Back (⌘[)")
        .accessibilityLabel("Back")
        // Over the page, not against the edge of the sidebar.
        .padding(.leading, 12)
    }
}
