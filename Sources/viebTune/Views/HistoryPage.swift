import SwiftUI

/// What you've played, day by day, on every device.
struct HistoryPage: View {
    let client: any MusicClient
    let library: String
    @Environment(\.scenePhase) private var phase
    @State private var returns = 0
    @State private var left = false

    var body: some View {
        let everywhere = PlayHistory.shared.everywhere
        // Again whenever you come back to the app: you may have listened elsewhere.
        Loading(id: "history \(everywhere) \(returns)") { everywhere ? (try? await client.plays(library)) ?? [] : [] } content: { HistoryDays(played: $0) }
            .onChange(of: phase) { if phase == .active, left { left = false; returns += 1 } else if phase != .active { left = true } }
    }
}

/// One flat list. Days with lists of their own would be measured whole, over and over, while scrolling.
private struct HistoryDays: View {
    let played: [Item]
    private var history: PlayHistory { .shared }
    @State private var rows: [Row]?
    @State private var width: CGFloat = 900

    private final class Day { let date: Date; let plays: [PlayHistory.Play]; init(_ date: Date, _ plays: [PlayHistory.Play]) { self.date = date; self.plays = plays } }
    private struct Row: Identifiable { let id: String; let day: Day; var index: Int? }
    private struct Needs: Equatable { let newest: UUID?, count: Int, cleared: [DateInterval], days: Int, played: Int, latest: Int? }

    var body: some View {
        Group {
            if let rows, rows.isEmpty {
                ContentUnavailableView("Nothing Yet", systemImage: "clock", description: Text("Songs you’ve heard show up here."))
            } else if let rows {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        HStack {
                            PageTitle("History")
                            Spacer()
                            #if os(macOS)
                            Menu { ClearHistory() } label: { Label("Clear", systemImage: "eraser") }
                                .menuIndicator(.hidden).buttonStyle(QuietButton(small: true)).fixedSize().help("Remove plays from the history")
                            #endif
                        }
                        ForEach(rows) { one in if one.index == nil { row(one) } else { row(one).padding(.horizontal, -rowInset) } }
                    }
                    .measuresWidth { width = $0 }
                    .pagePadding()
                }
            } else { Color.clear }
        }
        #if os(iOS)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Menu("Clear History", systemImage: "eraser") { ClearHistory() } } }
        #endif
        .onChange(of: Needs(newest: history.plays.first?.id, count: history.plays.count, cleared: history.cleared, days: history.keepsDays, played: played.count, latest: played.first?.lastViewedAt), initial: true) {
            if rows == nil { arrange() } else { withAnimation(.smooth(duration: 0.3)) { arrange() } }
        }
    }

    private func arrange() {
        let calendar = Calendar.current
        var new: [Row] = [], open: [PlayHistory.Play] = [], date: Date?
        func close() {
            guard let date, !open.isEmpty else { return }
            let day = Day(date, open)
            new.append(Row(id: "\(date.timeIntervalSince1970)", day: day))
            // Plays the server told us about get a new identity each time.
            for (i, play) in open.enumerated() { new.append(Row(id: "\(play.track.ratingKey) \(play.date.timeIntervalSince1970)", day: day, index: i)) }
            open = []
        }
        for play in history.shown(with: played) {
            if date == nil || !calendar.isDate(play.date, inSameDayAs: date!) { close(); date = calendar.startOfDay(for: play.date) }
            open.append(play)
        }
        close()
        rows = new
    }

    @ViewBuilder private func row(_ row: Row) -> some View {
        if let i = row.index {
            let play = row.day.plays[i]
            TrackRow(track: play.track, number: i + 1, style: .mixed, width: width, time: play.date, canBePlaying: rows?.first(where: { $0.index != nil })?.id == row.id) { [day = row.day] in
                Player.shared.play(day.plays.map(\.track), startingAt: i, title: "History")
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                Text(name(row.day.date)).font(.system(size: 19, weight: .bold))
                Spacer()
                Text(songs(row.day.plays.count)).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.top, 26).padding(.bottom, 8)
        }
    }

    private func name(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        let sameYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        return day.formatted(sameYear ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.day().month(.wide).year())
    }
}

/// What's in the "Clear" menu. Nothing is lost, so it doesn't ask.
struct ClearHistory: View {
    private var history: PlayHistory { .shared }

    private func buttons(_ all: [PlayHistory.Clearing]) -> some View {
        ForEach(all) { what in Button(what.title) { Haptics.drop(); history.clear(what) } }
    }

    var body: some View {
        Section("Remove from View") { buttons(PlayHistory.Clearing.recent) }
        Section { buttons(PlayHistory.Clearing.older) }
        Section { buttons([.all]) }
        if !history.cleared.isEmpty { Section { Button("Show Cleared Plays Again", systemImage: "arrow.uturn.backward") { history.bringBack() } } }
    }
}

struct HistorySettings: View {
    @Bindable private var history = PlayHistory.shared

    var body: some View {
        Section {
            Picker("Clear Automatically", selection: $history.keepsDays) {
                Text("Never").tag(0); Text("After a Week").tag(7); Text("After a Month").tag(30); Text("After 3 Months").tag(91); Text("After 6 Months").tag(182); Text("After a Year").tag(365)
            }
            Switch("Plays From Other Devices", isOn: $history.everywhere)
            LabeledContent("Clear Now") { Menu("Choose…") { ClearHistory() }.fixedSize() }
        } header: { Text("History") } footer: { Text("Cleared songs only disappear from view. Your server keeps its own play counts.") }
    }
}
