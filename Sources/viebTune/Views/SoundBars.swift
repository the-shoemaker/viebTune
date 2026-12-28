import QuartzCore
import SwiftUI

/// Six little bars that move with the music and sink to dots when it stops.
/// Plain layers: the system animates them, so they cost next to nothing.
struct SoundBars {
    let playing: Bool
    @Environment(\.self) private var environment

    @MainActor fileprivate func update(_ bars: BarsView) {
        bars.color = Color.accent.resolve(in: environment).cgColor
        bars.playing = playing
    }
}

extension Color {
    /// The chosen accent colour (the tint can't be read outside of SwiftUI).
    fileprivate static var accent: Color { UserDefaults.standard.string(forKey: "accent").flatMap(Accent.init)?.color ?? Accent.neutral.color }
}

#if os(macOS)
typealias PlatformView = NSView
extension SoundBars: NSViewRepresentable {
    func makeNSView(context: Context) -> BarsView { BarsView(frame: .zero) }
    func updateNSView(_ view: BarsView, context: Context) { update(view) }
}
#else
typealias PlatformView = UIView
extension SoundBars: UIViewRepresentable {
    func makeUIView(context: Context) -> BarsView { BarsView(frame: .zero) }
    func updateUIView(_ view: BarsView, context: Context) { update(view) }
}
#endif

/// Turns loudness into movement, the way Phonora does it: each band is measured against its own last few seconds.
/// Music that's loud all the way through still shows its quieter moments, and beats stick out.
struct BarResponse {
    private var floor = [Float](repeating: 0, count: 6), peak = [Float](repeating: 0, count: 6)
    private var average = [Float](repeating: 0, count: 6), before = [Float](repeating: 0, count: 6)
    private(set) var out = [Float](repeating: 0, count: 6)
    private var lowAverage: Float = 0, started = false
    private static let boost: [Float] = [1.05, 1, 1, 1.04, 1.12, 1.22]

    mutating func next(_ raw: [Float], after seconds: Double) -> [Float] {
        let frames = Float(min(max(seconds, 0), 0.1) * 60)
        func rate(_ x: Float) -> Float { 1 - pow(1 - x, frames) }
        func clamp(_ x: Float, _ a: Float = 0, _ b: Float = 1) -> Float { min(max(x, a), b) }
        let flux = started ? zip(raw, before).map { max(0, $0 - $1) }.reduce(0, +) / 6 : 0
        let low = raw[0] * 0.62 + raw[1] * 0.38
        lowAverage = started ? lowAverage + (low - lowAverage) * rate(0.06) : low
        let beat = clamp((low - lowAverage * 1.08) * 3.4, 0, 0.45)
        for b in 0..<6 {
            let x = raw[b]
            if started {
                floor[b] += (x - floor[b]) * rate(x < floor[b] ? 0.065 : 0.022)
                peak[b] += (x - peak[b]) * rate(x > peak[b] ? 0.32 : 0.012)
                average[b] += (x - average[b]) * rate(0.045)
            } else { floor[b] = x * 0.72; peak[b] = max(x, floor[b] + 0.055); average[b] = x }
            let range = max(0.055, peak[b] - floor[b])
            let place = clamp((x - floor[b]) / range), relative = clamp(0.42 + (x - average[b]) / range * 0.62)
            var target = ((place * 0.58 + relative * 0.42) * 0.74 + pow(x, 0.9) * 0.22) * Self.boost[b]
            if b == 0 { target += beat * 1.25 } else if b == 1 { target += beat * 0.68 } else if b >= 4 { target += flux * (b == 5 ? 0.9 : 0.55) }
            // Silence stays silent.
            let heard = clamp((x - 0.012) / 0.05)
            target = clamp(target) * heard * heard * (3 - 2 * heard)
            out[b] += (target - out[b]) * rate(target > out[b] ? (b < 2 && beat > 0.055 ? 0.52 : 0.38) : 0.12)
            before[b] = x
        }
        started = true
        return out
    }
}

final class BarsView: PlatformView {
    private static let count = 6, interval = 1.0 / 30
    /// Bass in the middle, treble at the edges.
    private static let order = [5, 3, 1, 0, 2, 4]
    private let bars = (0..<BarsView.count).map { _ in CALayer() }
    private var timer: Timer?
    private var response = BarResponse()
    private var last = 0.0
    private var shown = [CGFloat](repeating: 0, count: BarsView.count)

    var color: CGColor? { didSet { if color != oldValue { still { bars.forEach { $0.backgroundColor = color } } } } }
    var playing = false { didSet { if playing != oldValue { run() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(macOS)
        wantsLayer = true
        let root = layer!
        #else
        let root = layer
        #endif
        for bar in bars { bar.cornerCurve = .continuous; root.addSublayer(bar) }
        // Nobody watches them on a locked phone or in a covered window.
        #if os(macOS)
        let changes = [NSWindow.didChangeOcclusionStateNotification]
        #else
        let changes = [UIApplication.didEnterBackgroundNotification, UIApplication.willEnterForegroundNotification]
        #endif
        for name in changes { NotificationCenter.default.addObserver(self, selector: #selector(sightChanged), name: name, object: nil) }
    }

    private var isSeen = true
    @objc private func sightChanged(_ note: Notification) {
        #if os(macOS)
        guard let window, note.object as? NSWindow === window else { return }
        let seen = window.occlusionState.contains(.visible)
        #else
        let seen = note.name == UIApplication.willEnterForegroundNotification
        #endif
        if seen != isSeen { isSeen = seen; run() }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func still(_ change: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit()
    }

    private func place() {
        let width = min(bounds.width / 9, 2.4), gap = (bounds.width - width * CGFloat(Self.count)) / CGFloat(Self.count - 1)
        for (i, bar) in bars.enumerated() {
            bar.cornerRadius = width / 2
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: width + (bounds.height - width) * shown[i])
            bar.position = CGPoint(x: width / 2 + CGFloat(i) * (width + gap), y: bounds.midY)
        }
    }

    #if os(macOS)
    override func layout() { super.layout(); still(place) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); run() }
    #else
    override func layoutSubviews() { super.layoutSubviews(); still(place) }
    override func didMoveToWindow() { super.didMoveToWindow(); run() }
    #endif

    private func run() {
        timer?.invalidate(); timer = nil
        guard playing, isSeen, window != nil else {
            // From wherever they are right now straight down, quick and soft.
            shown = .init(repeating: 0, count: Self.count)
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.18)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.6, 0.3, 1))
            place()
            CATransaction.commit()
            return
        }
        response = BarResponse(); last = CACurrentMediaTime()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func step() {
        let now = CACurrentMediaTime()
        let levels = response.next(Player.shared.levels, after: now - last)
        last = now
        for i in 0..<Self.count { shown[i] = CGFloat(0.02 + pow(levels[Self.order[i]], 0.82) * 0.98) }
        CATransaction.begin()
        CATransaction.setAnimationDuration(Self.interval * 1.5)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        place()
        CATransaction.commit()
    }
}
