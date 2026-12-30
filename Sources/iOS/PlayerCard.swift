import SwiftUI

/// The big player. It grows out of the small one above the tabs and hangs on your finger all the way: opening, closing, and in between.
///
/// It lives in a window of its own above everything, so that it can be caught while it still moves. The system's own full screen covers
/// first have to arrive before they listen, and a page below them can't be touched until they're gone.
@MainActor @Observable
final class PlayerCard {
    static let shared = PlayerCard()

    /// 0: as small as the player above the tabs. 1: open.
    private(set) var open: CGFloat = 0
    private(set) var isMounted = false
    /// Between the two: the cover travels, the one on the page waits.
    private(set) var isMoving = false
    /// Folded up between the tabs, the small player shows less.
    var isInline = false
    /// Where the page's cover lies, so the travelling one lands exactly there.
    var cover: CGRect = .zero
    /// The small player on the screen, with the system's glass around it.
    private(set) var dock: CGRect = .zero
    @ObservationIgnored private weak var glass: UIView?
    /// What's in the glass is less high than the glass itself. The card has to end up exactly as big as that, or the last bit shows.
    func placed(_ content: CGRect) {
        glass = Self.tabs(window(of: .normal)?.rootViewController)?.bottomAccessory?.contentView.superview
        let whole = glass.map { $0.convert($0.bounds, to: nil) } ?? .zero
        let new = whole.height < 110 && whole.insetBy(dx: -1, dy: -1).contains(content) ? whole : content
        if dock != new { dock = new }
        Navigator.shared.dockTop = new.minY
    }
    private static func tabs(_ at: UIViewController?) -> UITabBarController? { at.flatMap { $0 as? UITabBarController ?? $0.children.lazy.compactMap(tabs).first } }
    private func window(of level: UIWindow.Level) -> UIWindow? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.windows.first { $0 !== window && $0.windowLevel == level } }
    /// While the card is there, it is the small player. Two of them would shine through each other.
    /// Not quite gone: hidden, it would have to wake up first and now and then came one picture late, with nothing there at all.
    private func showGlass(_ on: Bool) { let new = on ? 1 : 0.02; if let glass, abs(glass.alpha - new) > 0.001 { glass.alpha = new } }
    /// A big window has room for the timeline and all the buttons, like on the Mac.
    var isWide: Bool { SidebarLayout.shared.isThere && !isInline && dock.width >= 560 }
    static let wideHeight: CGFloat = 62
    /// The small player's cover, within it.
    var small: CGRect { let side: CGFloat = isWide ? min(dock.height - 14, 46) : 32; return CGRect(x: isWide ? 14 : 12, y: (dock.height - side) / 2, width: side, height: side) }
    var smallRadius: CGFloat { isWide ? 8 : 6 }

    /// What's on the screen right now, also in the middle of an animation.
    @ObservationIgnored fileprivate(set) var shown: CGFloat = 0 { didSet {
        if (shown > 0.6) != (oldValue > 0.6) { window?.rootViewController?.setNeedsStatusBarAppearanceUpdate() }
        #if !STORE
        if isLanding { drawn.append((CACurrentMediaTime(), shown)) }
        #endif
        // There, to the pixel. Not in the middle of drawing, where this comes from.
        if isLanding, shown < Self.there { DispatchQueue.main.async { [weak self] in if let self, shown < Self.there { land() } } }
    } }
    #if !STORE
    /// Every picture on the way down, to find out where one came late.
    @ObservationIgnored private var drawn: [(at: Double, open: CGFloat)] = []
    #endif
    /// On its way down by itself.
    @ObservationIgnored private var isLanding = false
    private static let there: CGFloat = 0.0008
    @ObservationIgnored private var window: CardWindow?
    /// Only the last animation may tidy up.
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var grabbed: CGFloat?

    /// How far a finger goes from open to closed.
    private var way: CGFloat { max(dock.minY, 200) }

    /// Called by the navigator. The speed is the finger's, downwards.
    func set(_ on: Bool, speed: CGFloat = 0) {
        guard on || isMounted else { return }
        mount()
        // On the finger, what's shown may still be one picture behind.
        let from = grabbed == nil ? shown : open
        grabbed = nil
        let goal: CGFloat = on ? 1 : 0
        run += 1
        let mine = run
        #if !STORE
        trace("player \(on ? "opens" : "closes") from \(Int(from * 100)) %, speed \(Int(speed))")
        #endif
        if on { window?.makeKeyAndVisible() } else {
            window?.rootViewController?.presentedViewController?.dismiss(animated: true)
            window?.endEditing(true)
        }
        // Carries on with the finger's speed. In parts of the way that's left, as springs want it.
        let left = goal - from, push = abs(left) > 0.02 ? min(max(-speed / way / left, -2), on ? 14 : 15) : 0
        // Closing slows down to a stop, however fast the flick: it lands on something that doesn't move. The faster the finger, the sooner it's there.
        let motion: Animation = Platform.reduceMotion ? .easeInOut(duration: 0.22) : on ? .interpolatingSpring(duration: 0.42, bounce: 0.1, initialVelocity: push)
            : Animation(Landing(duration: 0.34 - 0.14 * min(max(speed / 3000, 0), 1), push: push))
        isMoving = true
        isLanding = !on
        #if !STORE
        drawn = []
        #endif
        lift()
        withAnimation(motion, completionCriteria: .logicallyComplete) { open = goal } completion: { [weak self] in
            guard let self, run == mine else { return }
            if on { isMoving = false } else if shown < 0.004 { land() } else {
                // Closed in the middle of opening, some of that is still in it. The last picture sees to it, and if there is none, this does.
                Task { try? await Task.sleep(for: .seconds(0.5)); if self.run == mine { self.land() } }
            }
        }
    }

    /// It lies exactly on the small player now and looks the same. The two change places in one and the same picture:
    /// for only a moment both at once, their glass would add up and light up.
    private func land() {
        guard isLanding else { return }
        isLanding = false
        #if !STORE
        trace("player has landed, " + zip(drawn, drawn.dropFirst()).map { "\(Int(($1.at - $0.at) * 1000)):\(Int($1.open * 100))" }.joined(separator: " "))
        #endif
        isMoving = false
        unmount()
    }
    /// The same the other way round: it still looks like the small player, and takes its place the moment it's drawn.
    private func lift() {
        guard !Platform.reduceMotion else { return }
        window?.rootViewController?.view.layoutIfNeeded()
        showGlass(false)
    }

    // MARK: On the finger

    func grab() {
        mount()
        run += 1
        grabbed = shown
        isMoving = true
        isLanding = false
        lift()
        still { open = shown }
    }
    /// Downwards from where it was grabbed.
    func move(_ distance: CGFloat) {
        guard let grabbed else { return }
        let new = min(max(grabbed - distance / way, 0), 1)
        still { open = new }
    }
    func letGo(speed: CGFloat, at distance: CGFloat? = nil) {
        guard grabbed != nil else { return }
        // The last bit of the finger's way, and one picture further: the animation starts where it is, and would stand still for a moment first.
        if let distance { move(distance + speed / CGFloat(max(UIScreen.main.maximumFramesPerSecond, 60))) }
        // Where it would come to rest by itself. A flick counts whatever the distance.
        let rest = open - speed * 0.18 / way
        Navigator.shared.setStage(rest > 0.62, speed: speed)
    }

    private func still(_ change: () -> Void) {
        var now = Transaction(animation: nil)
        now.disablesAnimations = true
        withTransaction(now, change)
    }

    // MARK: The window

    private func mount() {
        guard !isMounted, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.windows.forEach { $0.endEditing(true) }
        isMounted = true
        let window = self.window ?? CardWindow(windowScene: scene)
        if window.rootViewController == nil {
            window.windowLevel = .normal + 1
            window.backgroundColor = .clear
            window.accessibilityViewIsModal = true
            window.rootViewController = CardHost(rootView: CardRoot())
            window.rootViewController?.view.backgroundColor = .clear
            window.pull()
        }
        self.window = window
        window.rootViewController?.view.alpha = 1
        window.isHidden = false
        window.layoutIfNeeded()
    }

    private func unmount() {
        isMounted = false
        showGlass(true)
        // Drawn in the same picture as the small player. The window itself would be gone one picture before that one comes.
        window?.rootViewController?.view.alpha = 0
        Task { try? await Task.sleep(for: .milliseconds(120)); if !isMounted { window?.isHidden = true } }
        window?.windowScene?.windows.first { $0 !== window && $0.windowLevel == .normal }?.makeKey()
    }

    /// Light or dark, as the pages below are. The player itself is always dark.
    fileprivate var pageScheme: ColorScheme { window?.windowScene?.windows.first { $0 !== window && $0.windowLevel == .normal }?.traitCollection.userInterfaceStyle == .light ? .light : .dark }

    /// The card on the screen as it is now.
    fileprivate func frame(in size: CGSize) -> CGRect { Self.frame(shown, dock: dock, size: size) }
    fileprivate static func frame(_ open: CGFloat, dock: CGRect, size: CGSize) -> CGRect {
        let dock = dock.width > 10 ? dock : CGRect(x: 20, y: size.height - 130, width: size.width - 40, height: 48)
        // Never past open, or the page behind would show, nor below the small player.
        let x = min(max(open, 0), 1)
        // The lower edge has only a few points to go. Spread over the whole way, it would be there long before the upper one and seem to stop short.
        // So it stays down until the card is halfway, and then both come to rest together.
        let up = 1 - min(x / 0.5, 1), top = dock.minY * (1 - x), bottom = size.height - (size.height - dock.maxY) * up * up
        return CGRect(x: dock.minX * (1 - x), y: top, width: dock.width + (size.width - dock.width) * x, height: bottom - top)
    }
}

/// Down in a given time, and then really there: a spring still creeps for a while when it looks as if it had arrived.
/// Starts as fast as the finger was and gets slower without a bump.
private struct Landing: CustomAnimation {
    let duration: Double
    /// In parts of the way that's left, a second.
    let push: Double
    private func left(_ time: Double) -> Double {
        let x = min(max(time / duration, 0), 1), rest = 1 - x, start = min(max(push * duration, -1), 3.5)
        return rest * rest * rest * (1 + (3 - start) * x)
    }
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        time >= duration ? nil : value.scaled(by: 1 - left(time))
    }
}

/// Touches beside the card go to the page below.
private final class CardWindow: UIWindow, UIGestureRecognizerDelegate {
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(panned))

    func pull() {
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let card = PlayerCard.shared
        guard card.isMounted, rootViewController?.presentedViewController != nil || (card.shown > 0.02 && card.frame(in: bounds.size).contains(point)) else { return nil }
        return super.hitTest(point, with: event)
    }

    @objc private func panned() {
        let card = PlayerCard.shared
        switch pan.state {
        case .began: letGo(); card.grab()
        case .changed: card.move(pan.translation(in: self).y)
        case .ended: card.letGo(speed: pan.velocity(in: self).y, at: pan.translation(in: self).y)
        case .cancelled, .failed: card.letGo(speed: 0)
        default: break
        }
    }

    /// The buttons follow the finger from the first touch, for what holding them does. Once it pulls, they mustn't also be pressed at the end.
    private func letGo() {
        var at = super.hitTest(pan.location(in: self), with: nil)
        while let view = at {
            for other in view.gestureRecognizers ?? [] where other !== pan && other.isEnabled && (other.state == .began || other.state == .changed) { other.isEnabled = false; other.isEnabled = true }
            at = view.superview
        }
    }
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        recognizer === pan && !(other is UIPanGestureRecognizer)
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer === pan else { return super.gestureRecognizerShouldBegin(recognizer) }
        // A menu or dialog, a slider or something being sorted has the finger already.
        guard rootViewController?.presentedViewController == nil, !HeldControls.shared.isHeld else { return false }
        let speed = pan.velocity(in: self), moving = PlayerCard.shared.shown < 0.99
        guard abs(speed.y) > abs(speed.x) * 1.1, speed.y > 0 || moving else { return false }
        // Lists scroll back to their top first.
        var at = hitTest(pan.location(in: self), with: nil)
        while let view = at {
            if let list = view as? UIScrollView, list.isScrollEnabled, list.contentOffset.y > -list.adjustedContentInset.top + 1 { return moving }
            at = view.superview
        }
        return true
    }
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        recognizer === pan && other is UIPanGestureRecognizer && other.view is UIScrollView
    }
}

private final class CardHost: UIHostingController<CardRoot> {
    override var preferredStatusBarStyle: UIStatusBarStyle {
        guard PlayerCard.shared.shown <= 0.6 else { return .lightContent }
        let page = view.window?.windowScene?.windows.first { $0 !== view.window }
        return page?.traitCollection.userInterfaceStyle == .light ? .darkContent : .lightContent
    }
    override func accessibilityPerformEscape() -> Bool { Navigator.shared.showStage(false); return true }
}

private struct CardRoot: View {
    @AppStorage("accent") private var accent = Accent.neutral
    var body: some View {
        let card = PlayerCard.shared
        GeometryReader { geo in
            if card.isMounted {
                GrowingCard(open: card.open, dock: card.dock, size: CGSize(width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing, height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom), edges: geo.safeAreaInsets)
                    .ignoresSafeArea()
            }
        }
        // Typing a playlist's name mustn't push the player up.
        .ignoresSafeArea(.keyboard)
        .tint(accent.color)
        .environment(\.colorScheme, .dark)
    }
}

/// Its shape comes from one number, so whatever happens on the way, everything stays together.
private struct GrowingCard: View, @preconcurrency Animatable {
    var open: CGFloat
    let dock: CGRect
    let size: CGSize
    let edges: EdgeInsets
    var animatableData: CGFloat { get { open } set { open = newValue } }

    private static func ramp(_ x: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat { let t = min(max((x - from) / (to - from), 0), 1); return t * t * (3 - 2 * t) }

    var body: some View {
        let card = PlayerCard.shared
        let _ = card.shown = open
        let calm = Platform.reduceMotion
        let frame = calm ? CGRect(origin: .zero, size: size) : PlayerCard.frame(open, dock: dock, size: size)
        let scale = frame.width / max(size.width, 1)
        // Round like the small player, then like the screen. Never rounder on the way, or the corner cuts into the cover. Fully open, the screen's own corners do it.
        let round = open >= 1 || calm ? 0 : min(frame.height / 2, dock.height / 2 + (46 - dock.height / 2) * Self.ramp(open, 0, 0.25))
        ZStack(alignment: .top) {
            // On the last bit the colours give way to what it lands on: the small player, already in its place.
            if card.isMoving, !calm { landing(1 - Self.ramp(open, 0.05, 0.24), scale, frame) }
            ArtworkBackdrop(path: Player.shared.track?.thumb).opacity(calm || !card.isMoving ? 1 : Self.ramp(open, 0.03, 0.3))
            NowPlaying()
                .padding(edges)
                .frame(width: size.width, height: size.height)
                .coordinateSpace(.named("player"))
                .scaleEffect(scale, anchor: .top)
                .opacity(calm ? 1 : Self.ramp(open, 0.34, 0.66)) // The card's lower edge passes over it first. What's left goes once the cover fills the card.
        }
        .frame(width: frame.width, height: frame.height, alignment: .top)
        // On top of the finished size: in the stack, which is as wide as the open page, it would drift to the left as the card shrinks.
        .overlay(alignment: .topLeading) { if card.isMoving, !calm { cover(scale, frame) } }
        .clipShape(RoundedRectangle(cornerRadius: round, style: .continuous))
        // Real glass, as clear or as frosted as the small player's own. The colours of the cover lie over it for most of the way.
        .background { if card.isMoving, !calm, open < 0.31 { Color.clear.glassEffect(.regular, in: RoundedRectangle(cornerRadius: round, style: .continuous)).environment(\.colorScheme, card.pageScheme) } }
        .opacity(calm ? open : 1)
        .shadow(color: .black.opacity(open >= 1 ? 0 : 0.3 * Self.ramp(open, 0.05, 0.4)), radius: 24, y: 4)
        .position(x: frame.midX, y: frame.midY)
    }

    /// What it turns into: the small player, whose text already goes along beside the cover.
    private func landing(_ shown: CGFloat, _ scale: CGFloat, _ frame: CGRect) -> some View {
        let cover = coverFrame(scale, frame)
        return MiniPlayer(isCopy: true, aside: max(cover.maxX - card.small.maxX, 0)).frame(width: max(frame.width, 1), height: max(dock.height, 1)).offset(y: max(cover.midY - dock.height / 2, 0)).opacity(shown)
        .foregroundStyle(Color.primary)
        .environment(\.colorScheme, card.pageScheme)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private var card: PlayerCard { .shared }

    /// From the page to its place in the small player, in one go: it leaves together with the card, shrinks all the way and gets slower towards the end.
    /// Its lower edge only ever goes down. If it hit the card's and had to turn around, the cover would seem to stop halfway.
    private func coverFrame(_ scale: CGFloat, _ frame: CGRect) -> CGRect {
        let big = card.cover, small = card.small, dock = card.dock
        guard big.width > 1, dock.width > 10 else { return small }
        func between(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat { a + (b - a) * x }
        let x = min(max(open, 0), 1), end = dock.minY + small.maxY, way = end - big.maxY
        // As fast as the card at first, whose upper edge has the whole height to go.
        let below = end - way * pow(x, max(dock.minY / max(way, 1), 1))
        let side = between(small.width, big.width, 1 - (1 - x) * (1 - x))
        // In the middle of where it was on the page, then over to the left, where the text finds room beside it.
        let middle = (big.midX - size.width / 2) * scale + frame.width / 2
        return CGRect(x: between(small.minX, middle - side / 2, Self.ramp(x, 0, 0.9)), y: below - side - frame.minY, width: side, height: side)
    }
    private func cover(_ scale: CGFloat, _ frame: CGRect) -> some View {
        let at = coverFrame(scale, frame), x = Self.ramp(open, 0.1, 1)
        return Artwork(path: Player.shared.track?.thumb, pixels: 1200, shape: .rounded(0))
            .tellsWhySilent()
            .frame(width: at.width, height: at.height)
            .clipShape(.rect(cornerRadius: card.smallRadius + ((card.cover.width < 100 ? 8 : 14) * scale - card.smallRadius) * x, style: .continuous))
            .shadow(color: .black.opacity(0.35 * x), radius: 18 * x, y: 10 * x)
            .position(x: at.midX, y: at.midY)
            .allowsHitTesting(false)
    }
}

/// The small player's side of it: pulling it up opens the big one along with the finger.
struct PullsUp: ViewModifier {
    @State private var follows: Bool?
    @GestureState private var touching = false

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { PlayerCard.shared.placed($0) }
            .simultaneousGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .updating($touching) { _, on, _ in on = true }
                .onChanged { drag in
                    if follows == nil {
                        follows = Player.shared.track != nil && -drag.translation.height > abs(drag.translation.width)
                        if follows == true { PlayerCard.shared.grab() }
                    }
                    if follows == true { PlayerCard.shared.move(drag.translation.height) }
                }
                .onEnded { drag in
                    if follows == true { PlayerCard.shared.letGo(speed: drag.velocity.height, at: drag.translation.height) }
                    follows = nil
                })
            // The system can take the touch away without a word.
            .onChange(of: touching) { if !touching, follows == true { PlayerCard.shared.letGo(speed: 0); follows = nil } }
    }
}
