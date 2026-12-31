import SwiftUI
import WatchKit

/// The whole cover from the top, running out into itself: soft, it fills the rest of the screen.
struct Backdrop: View {
    let path: String?
    var isDim = false
    /// Hardly anything lies over it: the cover is clear almost down to the text.
    var isBare = false
    /// 0…1, as the page scrolls over it: only its colors are left.
    var veil = 0.0

    var body: some View {
        ZStack {
            Color.black
            if let path {
                GeometryReader { geo in
                    let size = geo.size
                    ZStack(alignment: .top) {
                        RunOut(path: path).frame(width: size.width, height: size.height, alignment: .top).clipped()
                        Artwork(path: path, pixels: 400, shape: .rounded(0)).frame(width: size.width, height: size.width)
                            .mask { LinearGradient(stops: Self.fade(from: isBare ? 0.6 : 0.22, to: isBare ? 1 : 0.72), startPoint: .top, endPoint: .bottom) }
                            .opacity(1 - veil)
                    }
                    .frame(width: size.width, height: size.height)
                }
                .overlay { LinearGradient(stops: [.init(color: .black.opacity(isBare ? 0.18 : 0.3), location: 0), .init(color: .black.opacity(isBare ? 0 : 0.2), location: 0.25), .init(color: .black.opacity(isBare ? 0.05 : 0.42), location: 0.6), .init(color: .black.opacity(isBare ? 0.5 : 0.62), location: 1)], startPoint: .top, endPoint: .bottom) }
                .overlay { Color.black.opacity(0.5 * veil) }
                .opacity(isDim ? 0.4 : 1)
                .id(path).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.4), value: path)
        .animation(.smooth(duration: 0.35), value: isBare)
        .animation(.easeInOut(duration: 0.45), value: isDim)
        .ignoresSafeArea()
    }
    /// Long and eased, so there's no edge anywhere.
    private static func fade(from a: CGFloat, to b: CGFloat) -> [Gradient.Stop] {
        (0...8).map { i in let x = Double(i) / 8; return .init(color: .black.opacity(1 - x * x * (3 - 2 * x)), location: a + (b - a) * x) }
    }
}

/// Only the colors of a cover, quiet enough for a page full of text.
struct Glow: View {
    let path: String?
    var body: some View {
        ZStack {
            Color.black
            if let path {
                GeometryReader { geo in RunOut(path: path).frame(width: geo.size.width, height: geo.size.height, alignment: .top).clipped() }
                    .overlay { LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom) }
                    .id(path).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.5), value: path)
        .ignoresSafeArea()
    }
}

/// The cover and below it its lower edge mirrored, so small that enlarging it makes it soft. Blurring it would cost far more, and with the display dimmed there's hardly any power for that.
struct RunOut: View {
    let path: String
    @State private var image: CGImage?
    @MainActor private static var made: [(path: String, image: CGImage)] = []
    @MainActor private static func kept(_ path: String) -> CGImage? { made.first { $0.path == path }?.image }
    private static let wide = 8, high = 11

    var body: some View {
        GeometryReader { geo in
            if let image = image ?? Self.kept(path) {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: geo.size.width, height: max(geo.size.width * CGFloat(Self.high) / CGFloat(Self.wide), geo.size.height))
            }
        }
        .task(id: path) {
            if let kept = Self.kept(path) { image = kept; return }
            guard let cover = await ImageLoader.shared.image(path, size: 120)?.cgImage, let new = Self.make(cover), !Task.isCancelled else { return }
            Self.made = Array(([(path, new)] + Self.made.filter { $0.path != path }).prefix(8))
            withAnimation(.easeOut(duration: 0.25)) { image = new }
        }
    }
    private static func make(_ cover: CGImage) -> CGImage? {
        func paper(_ scale: Int) -> CGContext? {
            let paper = CGContext(data: nil, width: wide * scale, height: high * scale, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            paper?.interpolationQuality = .high
            return paper
        }
        guard let small = paper(1) else { return nil }
        let square = CGRect(x: 0, y: 0, width: wide, height: wide), rest = CGFloat(high - wide)
        // From below: what's mirrored, then the cover itself.
        small.saveGState(); small.translateBy(x: 0, y: rest); small.scaleBy(x: 1, y: -1); small.draw(cover, in: square); small.restoreGState()
        small.saveGState(); small.translateBy(x: 0, y: rest); small.draw(cover, in: square); small.restoreGState()
        // Enlarged in two steps, there are no squares to be seen.
        guard let tiny = small.makeImage(), let soft = paper(10) else { return nil }
        // Then laid over itself a few times, a little to every side: that takes away what's left of them.
        var n = 0.0
        for x in stride(from: -7.5, through: 7.5, by: 3) { for y in stride(from: -7.5, through: 7.5, by: 3) {
            n += 1
            soft.setAlpha(1 / n); soft.draw(tiny, in: CGRect(x: 0, y: 0, width: wide * 10, height: high * 10).insetBy(dx: -8, dy: -8).offsetBy(dx: x, dy: y))
        } }
        return soft.makeImage()
    }
}

/// Each part of the library has a color of its own, on the start page and on its list.
extension Page {
    var tone: Color {
        switch self {
        case .list(.downloaded): .teal
        case .list(.playlists): .purple
        case .list(.albums): .pink
        case .list(.artists): .orange
        case .list(.collections): .indigo
        case .list(.favorites): .red
        case .search: .blue
        default: .gray
        }
    }
}

/// 40 and 41 mm.
@MainActor let isSmallWatch = WKInterfaceDevice.current().screenBounds.width < 180

/// Pressed for a moment: the menu of whatever it is. A short press does what it always did.
struct Pressable<Label: View>: View {
    let item: Item
    /// Its place in the queue, if that's where it's shown.
    var entry: UUID?
    let press: () -> Void
    @ViewBuilder let label: Label
    @State private var wasLong = false

    var body: some View {
        Button { if wasLong { wasLong = false } else { press() } } label: { label }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in wasLong = true; Haptics.lift(); Navigator.shared.acting = .init(item: item, entry: entry) })
            // Lifted somewhere else, the button never hears of it.
            .onChange(of: Navigator.shared.acting == nil) { wasLong = false }
            .accessibilityAction(named: "More") { Navigator.shared.acting = .init(item: item, entry: entry) }
    }
}

/// A big cover with its name, for the shelves on the start page.
struct Tile: View {
    let item: Item
    var side: CGFloat = isSmallWatch ? 74 : 88
    var body: some View {
        Pressable(item: item) { if item.kind == .track { play([item], from: 0) } else { Navigator.shared.open(.item(item)) } } label: {
            VStack(alignment: item.kind == .artist ? .center : .leading, spacing: 3) {
                Artwork(path: item.thumb, pixels: 240, shape: item.kind == .artist ? .circle : .rounded(13), symbol: item.symbol).frame(width: side, height: side)
                    .overlay(alignment: .bottomTrailing) { DownloadMark(item: item).shadow(color: .black.opacity(0.6), radius: 3).padding(6) }
                Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if !item.detail.isEmpty { Text(item.detail).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
            }
            .frame(width: side)
        }
        .buttonStyle(Sinks())
    }
}

/// Gives way a little under the finger.
struct Sinks: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).scaleEffect(configuration.isPressed ? 0.95 : 1).opacity(configuration.isPressed ? 0.8 : 1).animation(.smooth(duration: 0.18), value: configuration.isPressed)
    }
}
