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

    var body: some View {
        let step = path.last
        ZStack {
            SheetFrame(title: title(step), back: step == nil ? nil : { forward = false; path.removeLast(); Task { forward = true } }, cancel: cancel, confirm: confirm(step)) { page(step) } below: { EmptyView() } extra: { extra(step) }
                .id(step)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: forward ? 36 : -36)), removal: .opacity.combined(with: .offset(x: forward ? -36 : 36))))
        }
        .animation(.smooth(duration: 0.3), value: path)
        .clipped()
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
                    ToolbarItem(placement: done.title == say("Done") ? .topBarTrailing : .confirmationAction) { Button(done.title, action: done.run) }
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

#if os(macOS)
/// How every dialog on the Mac looks: a quiet title, below it what stays in sight (a search field, for example), and the buttons that end it at the bottom.
/// The system's own bars in a sheet put the title askew, and draw hard lines.
struct SheetFrame<Content: View, Below: View, Extra: View>: View {
    let title: String
    var back: (() -> Void)?
    /// Leaves without keeping anything. Without it, there's nothing to cancel.
    var cancel: (() -> Void)?
    var confirm: (title: String, run: () -> Void)?
    var canConfirm = true
    @ViewBuilder let content: Content
    @ViewBuilder let below: Below
    /// At the left of the buttons.
    @ViewBuilder let extra: Extra
    /// Whether something lies under the title and under the buttons.
    @State private var under = [false, false]

    /// Blurs away what scrolls underneath, without an edge.
    private struct Veil: View {
        let edge: VerticalEdge
        let shown: Bool
        var body: some View {
            ZStack { Rectangle().fill(.ultraThinMaterial); Rectangle().fill(.background.opacity(0.85)) }
                // It begins well before the title or the buttons and is only done behind them.
                .mask {
                    let fade = PartFade.edge(edge == .top ? .bottom : .top).frame(height: 62)
                    VStack(spacing: 0) { if edge == .top { Color.black; fade } else { fade; Color.black } }
                }
                .padding(edge == .top ? .bottom : .top, -40)
                .opacity(shown ? 1 : 0).animation(.easeOut(duration: 0.2), value: shown)
                .allowsHitTesting(false)
        }
    }

    var body: some View {
        content
            .scrollEdgeEffectHidden(true, for: .all)
            .onScrollGeometryChange(for: [Bool].self) { g in
                let y = g.contentOffset.y + g.contentInsets.top
                return [y > 2, y + g.containerSize.height - g.contentInsets.top - g.contentInsets.bottom < g.contentSize.height - 2]
            } action: { under = $1 }
            .safeAreaInset(edge: .top, spacing: 0) { header.background { Veil(edge: .top, shown: under[0]) } }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer.background { Veil(edge: .bottom, shown: under[1]) } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let back {
                    Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                        .buttonStyle(QuietButton(round: true, small: true)).keyboardShortcut("[").help("Back").accessibilityLabel("Back")
                }
                Text(title).font(.system(size: 17, weight: .bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .frame(height: 28)
            below
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 8)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            extra
            Spacer(minLength: 0)
            if let cancel { Button("Cancel", action: cancel).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction) }
            if let confirm { Button(confirm.title, action: confirm.run).buttonStyle(PrimaryButton()).fontWeight(.semibold).keyboardShortcut(.defaultAction).disabled(!canConfirm) }
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 18)
    }
}

/// The search field of a dialog, across its whole width. Esc empties it first, and only then closes the dialog.
struct SheetSearch: View {
    let prompt: String
    @Binding var text: String
    let leave: () -> Void
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 13)).focused($focused).autocorrectionDisabled()
                .onExitCommand { if text.isEmpty { leave() } else { text = "" } }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(.primary.opacity(0.07), in: .capsule)
        .overlay { Capsule().strokeBorder(.primary.opacity(focused ? 0.22 : 0)) }
        .contentShape(Capsule()).onTapGesture { focused = true }
        .onAppear { focused = true }
    }
}

/// A row to press in a dialog: cover, two lines, and what stands at its end.
struct SheetRow<End: View>: View {
    let cover: String?, title: String, detail: String
    var isOn = false
    let press: () -> Void
    @ViewBuilder let end: (_ hovering: Bool) -> End
    @State private var hovering = false
    var body: some View {
        Button(action: press) {
            HStack(spacing: 12) {
                Artwork(path: cover, pixels: 120, shape: .rounded(6)).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                end(hovering)
            }
            .padding(.horizontal, 10).frame(height: 52)
            .background(.primary.opacity(hovering ? 0.08 : isOn ? 0.05 : 0), in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The name of a part of a dialog's list.
struct SheetHeading: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4).accessibilityAddTraits(.isHeader) }
}
#endif
