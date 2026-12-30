import SwiftUI

struct SidePanelView: View {
    static let width: CGFloat = 340
    let space: Namespace.ID
    /// The play bar lies over its lower end.
    let underBar: Bool
    private var nav: Navigator { .shared }

    var body: some View {
        switch nav.panel {
        case .lyrics:
            LyricsPanel(topInset: 60, bottomInset: underBar ? 16 + PlayerBar.height : 16, padding: 24, maxFont: 30)
                .background { ArtworkBackdrop(path: Player.shared.track?.thumb) }
                .ignoresSafeArea()
        case .queue: QueueView(underBar: underBar).padding(.bottom, underBar ? PlayerBar.height - 8 : 0).overlay(alignment: .leading) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1).ignoresSafeArea() }
        case .none: Color.clear
        }
    }
}

/// Where the cover lies, in the bar or in the big player. On the way from one to the other a third one travels, and these two wait.
struct CoverPlace: ViewModifier {
    let id: String, space: Namespace.ID
    func body(content: Content) -> some View { content.opacity(Navigator.shared.flight == nil ? 1 : 0).matchedGeometryEffect(id: "cover " + id, in: space) }
}
/// One cover for the whole way, sharp and never see-through. Two that fade into each other would let the page shine through, and the bar's small picture would be blown up.
struct TravellingCover: View {
    let space: Namespace.ID
    /// Whether the big player has room for a big cover, see Stage.
    let wide: Bool
    private var player: Player { .shared }
    var body: some View {
        let nav = Navigator.shared, big = nav.stage
        Artwork(path: player.track?.thumb, pixels: 1200, shape: .rounded(0))
            .tellsWhySilent()
            .clipShape(.rect(cornerRadius: big ? (wide ? 14 : 9) : 8, style: .continuous))
            .shadow(color: .black.opacity(big ? (wide ? 0.32 : 0.2) : 0), radius: big ? (wide ? 22 : 5) : 0, y: big ? (wide ? 11 : 2) : 0)
            .scaleEffect(big && !player.isPlaying ? 0.93 : 1)
            .matchedGeometryEffect(id: big ? "cover stage" : "cover bar", in: space, isSource: false)
            .opacity(nav.flight == nil ? 0 : 1)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Lyrics at full size with the player built in. The cover and buttons fly here from the play bar.
struct Stage: View {
    let space: Namespace.ID
    @State private var arrived = false
    private var player: Player { .shared }
    private var nav: Navigator { .shared }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            content(size)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .background { ArtworkBackdrop(path: player.track?.thumb)
            // Under the sidebar too, so its glass takes on the colours.
            .ignoresSafeArea() }
        .foregroundStyle(.white)
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea(edges: .vertical)
        .contentShape(Rectangle())
        .onAppear { withAnimation(.smooth(duration: 0.38)) { arrived = true } }
    }

    /// The same parts in other places, side by side or on top of each other: they glide there when the queue or the sidebar takes or gives back room.
    private func content(_ size: CGSize) -> some View {
        // Beside the queue in a small window there's only room for a narrow column.
        let wide = size.width > 760, tight = size.width < 420
        let stars: CGFloat = Extras.shared.ratings ? 24 : 0, titles: CGFloat = 46, controls: CGFloat = wide ? 164 : 140
        let cover = wide ? max(min(size.width * 0.34, size.height - 350, 480), 140) : 64
        let column = wide ? size.width * 0.44 : size.width, panel = wide ? max(cover, 280) : size.width - 60
        let top = wide ? max((size.height - cover - 18 - titles - stars - 14 - controls) / 2, 20) : 64
        let titleTop = wide ? top + cover + 18 : top + (64 - titles) / 2
        let controlsTop = wide ? titleTop + titles + stars + 14 : size.height - controls - 20
        let words = wide ? CGRect(x: column, y: 0, width: size.width - column, height: size.height)
                         : CGRect(x: 30, y: 64 + 64, width: size.width - 60, height: max(controlsTop - 128, 80))
        return ZStack(alignment: .topLeading) {
            lyrics(top: wide ? 72 : 24, bottom: wide ? 60 : 24, padding: wide ? 30 : 0)
                .frame(width: words.width, height: words.height).offset(x: words.minX, y: words.minY)
            artwork(cover, radius: wide ? 14 : 9).offset(x: wide ? (column - cover) / 2 : 30, y: top)
            title(wide ? .center : .leading)
                .frame(width: wide ? panel : size.width - 60 - 78 - (stars > 0 ? 100 : 0), height: titles, alignment: wide ? .center : .leading)
                .offset(x: wide ? (column - panel) / 2 : 30 + 78, y: titleTop)
            if let track = player.track {
                Stars(item: track, size: 13).frame(width: wide ? panel : 90, height: 16, alignment: wide ? .center : .trailing)
                    .offset(x: wide ? (column - panel) / 2 : size.width - 30 - 90, y: wide ? titleTop + titles + 8 : top + 24)
            }
            VStack(spacing: wide ? 14 : 8) {
                Scrubber(tint: .white, stacked: true)
                transport(wide ? 1.25 : tight ? 0.95 : 1.15, spacing: tight ? 4 : 12)
                extras(slider: !tight).padding(.top, wide ? 8 : 0)
            }
            .frame(width: panel, height: controls, alignment: .top)
            .offset(x: wide ? (column - panel) / 2 : 30, y: controlsTop)
        }
        .animation(.smooth(duration: 0.42), value: wide)
    }

    private func artwork(_ side: CGFloat, radius: CGFloat) -> some View {
        Melting(key: player.track?.thumb, isPicture: true) { Artwork(path: player.track?.thumb, pixels: 1200, shape: .rounded(radius)) }
            .tellsWhySilent(radius: radius)
            .modifier(CoverPlace(id: "stage", space: space))
            .frame(width: side, height: side)
            .shadow(color: .black.opacity(side < 120 ? 0.2 : 0.32), radius: side / 14, y: side / 28)
            .scaleEffect(player.isPlaying ? 1 : 0.93)
            .animation(.spring(response: 0.5, dampingFraction: 0.75), value: player.isPlaying)
    }

    private func title(_ alignment: HorizontalAlignment) -> some View {
        Melting(key: player.track?.id, alignment: alignment == .center ? .center : .leading) { VStack(alignment: alignment, spacing: 3) {
            LinkText(player.track?.title ?? say("Not Playing")) { if let track = player.track { nav.open(track) } }.font(.system(size: 19, weight: .bold))
            if let track = player.track {
                CreditLine(track: track)
                .font(.system(size: 14)).foregroundStyle(.white.opacity(0.65))
            }
        } }
        .lineLimit(1)
    }

    private func transport(_ scale: CGFloat, spacing: CGFloat) -> some View {
        Transport(scale: scale, spacing: spacing, roomForSkips: spacing < 10 ? 0 : 1).matchedGeometryEffect(id: "transport", in: space, properties: .position)
    }

    private func extras(slider: Bool) -> some View {
        // From edge to edge of the scrubber above; the round buttons stick out so that their symbols line up.
        HStack(spacing: 6) {
            KaraokeButton()
            TransportButton(symbol: "list.bullet", label: say("Queue"), size: 14, active: nav.panel == .queue, raised: true) { nav.toggleQueue() }
            PlayingMenu(size: 14)
            Spacer(minLength: 12)
            Volume(room: slider ? 1 : 0, tint: .white, width: 110)
        }
        .padding(.leading, -8)
    }

    private func lyrics(top: CGFloat, bottom: CGFloat, padding: CGFloat) -> some View {
        LyricsPanel(topInset: top, bottomInset: bottom, padding: padding)
            .opacity(arrived ? 1 : 0)
            .offset(y: arrived ? 0 : 36)
    }
}
