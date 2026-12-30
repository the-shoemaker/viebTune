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

    /// The timeline stays in the middle and goes almost up to the buttons on the right: they're 194 wide, 42 of it for karaoke.
    private var timeline: CGFloat { min(max(width - 60 - 2 * (152 + 42 * room(460, 510) + 24), 150), 400) }

    var body: some View {
        // The song on the left, the controls with their timeline in the middle, the rest on the right.
        HStack(spacing: 14) {
            nowPlaying.frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 1) {
                Transport(scale: 0.84, spacing: 3, roomForSkips: room(590, 660), roomForEnds: room(520, 580)).matchedGeometryEffect(id: "transport", in: space, properties: .position)
                Scrubber().opacity(player.track == nil ? 0.4 : 1).frame(width: timeline)
            }
            HStack(spacing: 0) {
                TransportButton(symbol: "quote.bubble", label: say("Lyrics"), size: 14, active: nav.panel == .lyrics, raised: true) { nav.toggleLyrics() }
                KaraokeButton(edge: .top).padding(.leading, 8).modifier(Yields(room: room(460, 510)))
                TransportButton(symbol: "list.bullet", label: say("Queue"), size: 14, active: nav.panel == .queue, raised: true) { nav.toggleQueue() }.padding(.leading, 8)
                VolumeButton().padding(.leading, 8)
                PlayingMenu(size: 14).padding(.leading, 8)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.leading, 18)
        .padding(.trailing, 14)
        .frame(height: 62)
        // The bar's contents move with it, not on their own.
        .geometryGroup()
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: 980)
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
        .padding(.trailing, inset)
    }

    private var nowPlaying: some View {
        HStack(spacing: 11) {
            Button { nav.showStage(true) } label: {
                Melting(key: player.track?.thumb, isPicture: true) { Artwork(path: player.track?.thumb, pixels: 160, shape: .rounded(8)) }.tellsWhySilent(radius: 8).modifier(CoverPlace(id: "bar", space: space)).frame(width: 46, height: 46)
            }
            .buttonStyle(.plain)
            .disabled(player.track == nil)
            .help("Open the full player")
            .accessibilityLabel("Open the full player")
            Melting(key: player.track?.id) { if let track = player.track {
                // Song, artist, album and year, each on its own line.
                VStack(alignment: .leading, spacing: 0) {
                    LinkText(track.title) { nav.open(track) }.font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.primary)
                    ArtistLink(item: track).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    if !track.albumName.isEmpty {
                        HStack(spacing: 4) { LinkText(track.albumName) { nav.open(track) }; YearLabel(track: track) }
                            .font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                }
                .lineLimit(1)
                .contextMenu { ItemMenu(item: track, isPlaying: true) }
            } else {
                Text("Not Playing").font(.system(size: 12.5)).foregroundStyle(.secondary)
            } }
        }
    }
}
