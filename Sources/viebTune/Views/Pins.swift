import SwiftUI

/// Your pins in your order: drag them, or take one off. The shelf on Home and the sidebar both follow it.
struct PinsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var layout: SidebarLayout { .shared }
    private struct Pin: Identifiable { let item: Item; var id: String { item.kind.rawValue + item.ratingKey } }

    #if os(macOS)
    private static let rowHeight: CGFloat = 54
    #else
    private static var rowHeight: CGFloat { 62 * TextScale.now }
    #endif

    var body: some View {
        let pins = layout.pinned.map(Pin.init)
        SheetPage(title: say("Pinned"), cancel: (say("Done"), { dismiss() })) {
            if pins.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "pin").font(.system(size: 36, weight: .light)).foregroundStyle(.secondary)
                    Text("Nothing is pinned").font(.scaled(size: 17, weight: .semibold))
                    Text("Albums, artists, songs, playlists and collections can be pinned in their menu.").font(.scaled(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: 320).padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    ReorderList(entries: pins, rowHeight: Self.rowHeight) { layout.movePin(from: $0, to: $1) } row: { row($0.item) }
                        .partCard().padding(20)
                }
            }
        }
        .animation(.smooth(duration: 0.3), value: pins.count)
    }

    private func row(_ item: Item) -> some View {
        HStack(spacing: 12) {
            Button { Haptics.tick(); layout.pin(item, false) } label: { Image(systemName: "minus.circle.fill").font(.scaled(size: 19)).symbolRenderingMode(.palette).foregroundStyle(.white, .red).frame(width: 34).frame(maxHeight: .infinity).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Unpin").accessibilityLabel("Unpin \(item.title)")
            Artwork(path: item.thumb, pixels: 120, shape: item.kind == .artist ? .circle : .rounded(6), symbol: item.kind == .artist ? "music.microphone" : "music.note").frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                Text([item.kind.title, item.kind == .album || item.kind == .track ? item.artistName : ""].filter { !$0.isEmpty }.joined(separator: " • ")).font(.scaled(size: rowFont - 2)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
    }
}
