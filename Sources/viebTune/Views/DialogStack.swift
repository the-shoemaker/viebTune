import SwiftUI

/// Pages of a dialog that lead into each other. iPhone: the system's navigation. Mac: a quiet title with a glass back button,
/// and the buttons that end it always in sight at the bottom.
struct DialogStack<Step: Hashable, Page: View, Extra: View>: View {
    @Binding var path: [Step]
    let title: (Step?) -> String
    /// Leaves without keeping anything. Without it, there's nothing to cancel.
    var cancel: (() -> Void)?
    let confirm: (Step?) -> (title: String, run: () -> Void)?
    @ViewBuilder let page: (Step?) -> Page
    /// Mac: at the left of the bottom bar.
    @ViewBuilder let extra: (Step?) -> Extra

    #if os(macOS)
    @State private var forward = true
    /// Whether something lies under the title and under the buttons.
    @State private var under = [false, false]

    /// Blurs away what scrolls underneath, without an edge. In a sheet the system draws a hard bar with a line instead.
    private struct Veil: View {
        let edge: VerticalEdge
        let shown: Bool
        var body: some View {
            ZStack { Rectangle().fill(.ultraThinMaterial); Rectangle().fill(.background.opacity(0.72)) }
                .mask { LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .clear, location: 1)], startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top) }
                .padding(edge == .top ? .bottom : .top, -14)
                .opacity(shown ? 1 : 0).animation(.easeOut(duration: 0.2), value: shown)
                .allowsHitTesting(false)
        }
    }

    var body: some View {
        let step = path.last
        ZStack {
            page(step)
                .scrollEdgeEffectHidden(true, for: .all)
                .onScrollGeometryChange(for: [Bool].self) { g in
                    let y = g.contentOffset.y + g.contentInsets.top
                    return [y > 2, y + g.containerSize.height - g.contentInsets.top - g.contentInsets.bottom < g.contentSize.height - 2]
                } action: { under = $1 }
                .safeAreaInset(edge: .top, spacing: 0) { header(step).background { Veil(edge: .top, shown: under[0]) } }
                .safeAreaInset(edge: .bottom, spacing: 0) { footer(step).background { Veil(edge: .bottom, shown: under[1]) } }
                .id(step)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: forward ? 36 : -36)), removal: .opacity.combined(with: .offset(x: forward ? -36 : 36))))
        }
        .animation(.smooth(duration: 0.3), value: path)
        .clipped()
    }

    private func header(_ step: Step?) -> some View {
        HStack(spacing: 12) {
            if step != nil {
                Button { forward = false; path.removeLast(); Task { forward = true } } label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                    .buttonStyle(QuietButton(round: true, small: true)).keyboardShortcut("[").help("Back").accessibilityLabel("Back")
            }
            Text(title(step)).font(.system(size: 17, weight: .bold)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: 28).padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 8)
    }

    private func footer(_ step: Step?) -> some View {
        HStack(spacing: 10) {
            extra(step)
            Spacer(minLength: 0)
            if let cancel { Button("Cancel", action: cancel).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction) }
            if let done = confirm(step) { Button(done.title, action: done.run).buttonStyle(PrimaryButton()).fontWeight(.semibold).keyboardShortcut(.defaultAction) }
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 18)
    }
    #else
    var body: some View {
        NavigationStack(path: $path) {
            dressed(nil).navigationDestination(for: Step.self) { dressed($0) }
        }
    }

    private func dressed(_ step: Step?) -> some View {
        page(step)
            .navigationTitle(title(step))
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                if let cancel, step == nil { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) } }
                if let done = confirm(step) {
                    // Only what adds or saves something is filled. Just closing isn't worth a white button.
                    ToolbarItem(placement: done.title == "Done" ? .topBarTrailing : .confirmationAction) { Button(done.title, action: done.run) }
                }
            }
    }
    #endif
}

extension DialogStack where Extra == EmptyView {
    init(path: Binding<[Step]>, title: @escaping (Step?) -> String, cancel: (() -> Void)? = nil, confirm: @escaping (Step?) -> (title: String, run: () -> Void)?, @ViewBuilder page: @escaping (Step?) -> Page) {
        self.init(path: path, title: title, cancel: cancel, confirm: confirm, page: page, extra: { _ in EmptyView() })
    }
}
