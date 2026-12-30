import SwiftUI

/// An album opened because of one of its songs leads to it: the page comes in as always, then the song moves softly to the middle and lights up for a moment,
/// just as a setting does that was searched for.
@MainActor @Observable
final class SongAim {
    static let shared = SongAim()
    struct Aim { let song: Item, turn: Int, at = Date(), wait: Double }
    private(set) var aim: Aim?
    /// The song that is lit up right now.
    private(set) var lit: String?
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var shining: Task<Void, Never>?

    /// Right before its album opens. The big player needs a moment longer to get out of the way.
    func lead(to song: Item) { turn += 1; aim = Aim(song: song, turn: turn, wait: Navigator.shared.stage ? 0.7 : 0.45) }
    func forget() { aim = nil }
    func light(_ song: String) {
        shining?.cancel()
        shining = Task {
            lit = song
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { lit = nil }
        }
    }
}

struct LeadsToSong: ViewModifier {
    let album: String, tracks: [Item]
    @Binding var find: String
    /// The last one this page led to. Coming back to it later, nothing moves again.
    @State private var done = 0
    @State private var appeared = Date()
    /// Whoever scrolls by hand knows where they want to go.
    @State private var isHeld = false
    @State private var isMoving = false
    #if os(iOS)
    @Environment(CoverZoom.Arrival.self) private var arrival: CoverZoom.Arrival?
    private var isComing: Bool { arrival?.isTravelling == true }
    #else
    private var isComing: Bool { CoverFlight.shared.flight != nil }
    #endif

    func body(content: Content) -> some View {
        ScrollViewReader { page in
            content
                .onScrollPhaseChange { _, new in
                    isMoving = new == .animating
                    if new == .interacting || new == .decelerating { isHeld = true }
                }
                .task(id: [SongAim.shared.aim?.turn ?? 0, tracks.count]) { await lead(page) }
        }
    }

    private func lead(_ page: ScrollViewProxy) async {
        guard let aim = SongAim.shared.aim, aim.turn != done, Date() < aim.at + 12, Autoplay.same(aim.song.parentRatingKey, album),
              let song = tracks.first(where: { Autoplay.same($0.ratingKey, aim.song.ratingKey) }) else {
            // Only a part of the album is shown: the song may be among the rest.
            if let aim = SongAim.shared.aim, aim.turn != done, Date() < aim.at + 1, !find.isEmpty, Autoplay.same(aim.song.parentRatingKey, album) { find = "" }
            return
        }
        isHeld = false
        let isNew = appeared > aim.at - 0.1
        if !find.isEmpty { find = ""; try? await Task.sleep(for: .seconds(0.4)) }
        // First the page is there, with its cover in place.
        let from = isNew ? max(aim.at + aim.wait, appeared + 0.35) : aim.at + (aim.wait > 0.5 ? aim.wait : 0.1)
        while Date() < from || isComing { try? await Task.sleep(for: .milliseconds(30)); if Task.isCancelled { return } }
        guard !isHeld else { done = aim.turn; return }
        done = aim.turn
        withAnimation(Platform.reduceMotion ? nil : .easeInOut(duration: 0.55)) { page.scrollTo(song.id, anchor: .center) }
        // It lights up once it stands still, or right away if it already did.
        try? await Task.sleep(for: .milliseconds(80))
        for _ in 0..<40 where isMoving && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(25)) }
        if !Task.isCancelled { SongAim.shared.light(song.id) }
    }
}
