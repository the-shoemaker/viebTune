#if DEV
import SwiftUI
import WidgetKit

/// The Lock Screen's widgets in their real sizes, with ordinary, long and short texts. Opens with VIEBTUNE_SHOW=locktour. The colourless ones of the Home Screen are below.
struct LockTour: View {
    @State private var now: NowNote?
    private var notes: [NowNote] {
        guard var one = now else { return [] }
        one.isPlaying = false; one.position = 83; one.duration = 247; one.isFavorite = true
        var long = one, short = one
        long.song.title = "The Unreasonably Long Song Title That Never Seems to End (Live at the Old Harbour)"
        long.song.artist = "The Paper Lanterns feat. Mira Vale & the Philharmonic Orchestra of Nowhere"
        short.song.title = "Ö"; short.song.artist = ""
        return [one, long, short]
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ForEach(Array(notes.enumerated()), id: \.offset) { at, note in
                    NowView(family: .accessoryInline, now: note, look: .colors, button: .favorite, below: .next, shelf: [], hasGround: false).frame(width: 234, height: 26).lineLimit(1)
                    HStack(spacing: 14) {
                        size(NowView(family: .accessoryRectangular, now: note, look: .colors, button: [NowButton.favorite, .speakers, .none][at], below: .next, shelf: [], hasGround: false), 160)
                        size(NowView(family: .accessoryCircular, now: note, look: .colors, button: .favorite, below: .next, shelf: [], hasGround: false), 72)
                    }
                    HStack(spacing: 14) { size(ThingView(family: .accessoryRectangular, thing: note.song, shuffled: at == 1, hasGround: false), 160); size(ThingView(family: .accessoryCircular, thing: note.song, shuffled: at == 1, hasGround: false), 72) }
                }
                HStack(spacing: 14) { size(NowView(family: .accessoryRectangular, now: nil, look: .colors, button: .favorite, below: .next, shelf: [], hasGround: false), 160); size(NowView(family: .accessoryCircular, now: nil, look: .colors, button: .favorite, below: .next, shelf: [], hasGround: false), 72) }
                HStack(spacing: 14) { size(ThingView(family: .accessoryRectangular, thing: nil, hasGround: false), 160); size(ThingView(family: .accessoryCircular, thing: nil, hasGround: false), 72) }
            }
            .padding(.vertical, 60).frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white).background(LinearGradient(colors: [.indigo, .black], startPoint: .top, endPoint: .bottom)).environment(\.colorScheme, .dark).ignoresSafeArea()
        .task { while now == nil { now = Board.now; try? await Task.sleep(for: .milliseconds(300)) } }
    }
    private func size(_ view: some View, _ width: CGFloat) -> some View { view.frame(width: width, height: 72).overlay { RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.15), lineWidth: 0.5) } }
}
#endif
