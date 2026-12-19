#if os(iOS)
import SwiftUI
import UIKit

/// Lets a pressed cover become the cover of the page it opens. By itself the system stretches it over the whole page, so there are two of them
/// for a moment. UIKit can line the two up, but SwiftUI doesn't offer that: this adds it to every zoom SwiftUI starts.
@MainActor enum CoverZoom {
    /// Lies exactly behind the large cover of a page.
    final class Mark: UIView { weak var arrival: Arrival? }
    struct MarkView: UIViewRepresentable {
        let arrival: Arrival?
        func makeUIView(context: Context) -> Mark { let mark = Mark(); mark.isUserInteractionEnabled = false; mark.arrival = arrival; return mark }
        func updateUIView(_ view: Mark, context: Context) { view.arrival = arrival }
    }

    /// Whether a page's cover is under way.
    @MainActor @Observable final class Arrival {
        private(set) var isTravelling = false
        @ObservationIgnored private var landing: Task<Void, Never>?

        fileprivate func begin(_ page: UIViewController) {
            guard let trip = page.transitionCoordinator else { return }
            var top = page
            while let parent = top.parent, !(parent is UINavigationController) { top = parent }
            if let to = trip.viewController(forKey: .to), to === top || to === page { arrive() } else { leave(trip) }
        }
        private func arrive() {
            guard landing == nil else { return }
            isTravelling = true
            landing = Task {
                try? await Task.sleep(for: .milliseconds(120))
                withAnimation(.easeOut(duration: 0.28)) { isTravelling = false }
                landing = nil
            }
        }
        private func leave(_ trip: any UIViewControllerTransitionCoordinator) {
            // While the page hangs on your finger, all of it does.
            if trip.isInteractive {
                trip.notifyWhenInteractionChanges { [weak self] in if !$0.isCancelled { self?.clear() } }
            } else { clear() }
            trip.animate(alongsideTransition: nil) { [weak self] in if $0.isCancelled { self?.isTravelling = false } }
        }
        private func clear() { landing?.cancel(); withAnimation(.easeOut(duration: 0.1)) { isTravelling = true } }
    }

    static func install() {
        typealias Zoom = @convention(c) (AnyObject, Selector, UIViewController.Transition.ZoomOptions?, AnyObject) -> AnyObject
        let name = NSSelectorFromString("zoomWithOptions:sourceViewProvider:")
        guard let method = class_getClassMethod(UIViewController.Transition.self, name) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: Zoom.self)
        let aligned: @convention(block) (AnyObject, UIViewController.Transition.ZoomOptions?, AnyObject) -> AnyObject = { type, given, source in
            let options = (given?.copy() as? UIViewController.Transition.ZoomOptions) ?? UIViewController.Transition.ZoomOptions()
            if options.__alignmentRectProvider == nil {
                options.__alignmentRectProvider = { context in MainActor.assumeIsolated { place(in: context.zoomedViewController) } }
            }
            return original(type, name, options, source)
        }
        method_setImplementation(method, imp_implementationWithBlock(aligned))
    }

    /// Null lets the system do what it always does: on pages without a cover, and where it has been scrolled away.
    private static func place(in page: UIViewController) -> CGRect {
        guard let view = page.viewIfLoaded else { return .null }
        view.layoutIfNeeded()
        guard let mark = find(in: view), mark.bounds.width > 1 else { return .null }
        let rect = mark.convert(mark.bounds, to: view)
        guard rect.minY > 0, rect.maxY < view.bounds.maxY else { return .null }
        mark.arrival?.begin(page)
        return rect
    }
    private static func find(in view: UIView) -> Mark? {
        if let mark = view as? Mark { return mark }
        for child in view.subviews { if let found = find(in: child) { return found } }
        return nil
    }
}
#endif
