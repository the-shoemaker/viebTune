import SwiftUI

/// Floating glass bar, only as wide as the content beside the sidebar.
struct PlayerBar: View, Animatable {
    static let height: CGFloat = 74
    let space: Namespace.ID
    private var player: Player { .shared }
    private var nav: Navigator { .shared }
    /// How wide everything beside the sidebar is, and how much of it a side panel takes.
    /// While that opens, the bar is laid out anew for every picture: its parts can't drift apart.
    let total: CGFloat
    var inset: CGFloat
    var animatableData: CGFloat { get { inset } set { inset = newValue } }
    private var width: CGFloat { min(total - inset - 40, 980) }
    /// What there's no room for makes itself small little by little, the less important first.
    private func room(_ from: CGFloat, _ to: CGFloat) -> CGFloat { let x = min(max((width - from) / (to - from), 0), 1); return x * x * (3 - 2 * x) }

    var body: some View {
        let slider = Extras.shared.skipBack + Extras.shared.skipAhead > 0 ? room(670, 770) : room(600, 700)
        HStack(spacing: 14) {
            Transport(scale: 0.92, spacing: 3, roomForSkips: room(590, 660), roomForEnds: room(520, 580)).matchedGeometryEffect(id: "transport", in: space, properties: .position)
            nowPlaying.frame(maxWidth: .infinity)
            HStack(spacing: 0) {
                TransportButton(symbol: "quote.bubble", label: "Lyrics", size: 14, active: nav.panel == .lyrics, raised: true) { nav.toggleLyrics() }
                KaraokeButton(edge: .top).padding(.leading, 8).modifier(Yields(room: room(460, 510)))
                TransportButton(symbol: "list.bullet", label: "Queue", size: 14, active: nav.panel == .queue, raised: true) { nav.toggleQueue() }.padding(.leading, 8)
                PlayingMenu(size: 14).padding(.leading, 8)
                Volume(room: slider).padding(.leading, 8)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 12 + 8 * slider)
        .frame(height: 58)
        // The bar's contents move with it, not on their own.
        .geometryGroup()
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: 980)
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .padding(.trailing, inset)
    }

    @ViewBuilder private func title(_ track: Item) -> some View {
        LinkText(track.title) { nav.open(track) }.fontWeight(.semibold).foregroundStyle(.primary)
        Text("•").foregroundStyle(.tertiary)
    }

    private var nowPlaying: some View {
        HStack(spacing: 10) {
            Button { nav.showStage(true) } label: {
                Melting(key: player.track?.thumb, isPicture: true) { Artwork(path: player.track?.thumb, pixels: 160, shape: .rounded(7)) }.matchedGeometryEffect(id: "cover", in: space).frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(player.track == nil)
            .help("Open the full player")
            .accessibilityLabel("Open the full player")
            VStack(alignment: .leading, spacing: 4) {
                Melting(key: player.track?.id) { if let track = player.track {
                    // With long names the album gives way first, before anything is squeezed into nothing.
                    ViewThatFits(in: .horizontal) {
                        if width > 820, !track.albumName.isEmpty {
                            HStack(spacing: 5) { title(track); CreditLine(track: track).whole }
                            HStack(spacing: 5) { title(track); CreditLine(track: track).shortened }
                        }
                        HStack(spacing: 5) { title(track); ArtistLink(item: track) }
                    }
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contextMenu { ItemMenu(item: track, isPlaying: true) }
                } else {
                    Text("Not Playing").foregroundStyle(.secondary)
                } }
                Scrubber().opacity(player.track == nil ? 0.4 : 1)
            }
            .font(.system(size: 12.5))
        }
    }
}
