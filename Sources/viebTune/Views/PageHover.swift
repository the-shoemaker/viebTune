import SwiftUI

extension View {
    /// Like `onHover`, but covers and rows that pass under the sidebar don't react while the pointer is on the sidebar.
    func pageHover(_ action: @escaping (Bool) -> Void) -> some View {
        #if os(macOS)
        modifier(PageHover(action: action))
        #else
        onHover(perform: action)
        #endif
    }
}

#if os(macOS)
private struct PageHover: ViewModifier {
    let action: (Bool) -> Void
    @State private var inside = false

    @ViewBuilder func body(content: Content) -> some View {
        // Continuous, because the pointer can move onto the sidebar without leaving the cover.
        if UserDefaults.standard.bool(forKey: "plainHover") { content.onHover(perform: action) } else { content.onContinuousHover { phase in
            let now = if case .active = phase { !SidebarMaterial.isUnderPointer } else { false }
            guard now != inside else { return }
            inside = now
            if SidebarMaterial.pretended != nil { print("hover", now) }
            action(now)
        } }
    }
}
#endif
