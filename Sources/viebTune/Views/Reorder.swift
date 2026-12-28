import SwiftUI

/// Rows of one height that can be sorted by a handle. They only move up and down, and never out of the list.
struct ReorderList<Entry: Identifiable, Row: View>: View {
    let entries: [Entry]
    let rowHeight: CGFloat
    let move: (_ from: Int, _ to: Int) -> Void
    @ViewBuilder let row: (Entry) -> Row

    private struct Drag { let id: Entry.ID, from: Int; var way: CGFloat, target: Int }
    @State private var drag: Drag?
    /// The one moved last lies on top until it has landed, and after that it makes no difference.
    @State private var onTop: Entry.ID?
    /// Falls back by itself when the system takes the touch away.
    @GestureState private var holding = false
    /// Put back with Escape: the rest of this drag does nothing.
    @State private var cancelled = false

    private func top(_ i: Int, _ id: Entry.ID) -> CGFloat {
        guard let drag else { return CGFloat(i) * rowHeight }
        if id == drag.id { return lifted(drag) }
        let others = i > drag.from ? i - 1 : i
        return CGFloat(others >= drag.target ? others + 1 : others) * rowHeight
    }
    /// A little give at both ends instead of a hard stop.
    private func lifted(_ drag: Drag) -> CGFloat {
        let y = CGFloat(drag.from) * rowHeight + drag.way, end = CGFloat(entries.count - 1) * rowHeight
        return y < 0 ? max(y * 0.15, -8) : y > end ? end + min((y - end) * 0.15, 8) : y
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear.frame(height: CGFloat(entries.count) * rowHeight)
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                let up = drag?.id == entry.id
                HStack(spacing: 0) {
                    row(entry)
                    Image(systemName: "line.3.horizontal").font(.system(size: 15)).foregroundStyle(.tertiary)
                        .frame(width: 48, height: rowHeight).contentShape(Rectangle())
                        .gesture(sorting(entry, i))
                        .accessibilityHidden(true)
                }
                .frame(height: rowHeight)
                .background { if up { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.regularMaterial).shadow(color: .black.opacity(0.25), radius: 10, y: 4) } }
                .overlay(alignment: .bottom) { if !up, i < entries.count - 1 { Divider().padding(.leading, 52) } }
                .scaleEffect(up ? 1.02 : 1)
                .offset(y: top(i, entry.id))
                .zIndex(onTop == entry.id ? 1 : 0)
                .animation(up ? nil : .spring(response: 0.3, dampingFraction: 0.82), value: top(i, entry.id))
                .transition(.opacity)
                .accessibilityAction(named: "Move Up") { if i > 0 { move(i, i - 1) } }
                .accessibilityAction(named: "Move Down") { if i < entries.count - 1 { move(i, i + 1) } }
            }
        }
        .onChange(of: holding) { if !holding { drop() } }
        .onDisappear { if drag != nil { DragCancel.shared.ended() } }
    }

    private func sorting(_ entry: Entry, _ i: Int) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .updating($holding) { _, holding, _ in holding = true }
            .onChanged { value in
                guard !cancelled else { return }
                if drag == nil {
                    Haptics.lift()
                    onTop = entry.id
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { drag = Drag(id: entry.id, from: i, way: 0, target: i) }
                    DragCancel.shared.began(putBack)
                }
                guard var now = drag, now.id == entry.id else { return }
                now.way = value.translation.height
                let exact = lifted(now) / rowHeight
                // Clearly past the middle, or two neighbours would keep swapping on the line between them.
                if abs(exact - CGFloat(now.target)) > 0.6 { now.target = min(max(Int(exact.rounded()), 0), entries.count - 1); Haptics.tick() }
                drag = now
            }
    }

    private func putBack() {
        guard drag != nil else { return }
        cancelled = true
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { drag = nil }
        Haptics.tick()
    }

    private func drop() {
        cancelled = false
        guard let done = drag else { return }
        DragCancel.shared.ended()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
            drag = nil
            if done.target != done.from { move(done.from, done.target) }
        }
        Haptics.drop()
    }
}
