import XCTest

/// Real taps and drags against the pretend servers of scripts/dev. Run with scripts/test-ios.sh.
@MainActor
class AppTest: XCTestCase {
    let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        Impatience.install()
    }

    @discardableResult
    func open(_ steps: String = "", server: String = "http://127.0.0.1:32499", more: [String: String] = [:], arguments: [String] = []) -> XCUIApplication {
        app.launchEnvironment = ["VIEBTUNE_SERVER": server, "VIEBTUNE_SHOW": steps].merging(more) { _, b in b }
        // Whatever a test before this one has switched on.
        app.launchArguments = (steps.contains("offline") ? [] : ["-offlineMode", "<false/>"]) + arguments
        app.launch()
        return app
    }

    func at(_ x: Double, _ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }

    /// A drag with the finger, optionally let go while still moving.
    func drag(from a: (Double, Double), to b: (Double, Double), speed: Double = 1200, hold: Double = 0) {
        at(a.0, a.1).press(forDuration: 0.01, thenDragTo: at(b.0, b.1), withVelocity: XCUIGestureVelocity(speed), thenHoldForDuration: hold)
    }

    func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    func pause(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}

/// XCUITest waits until every animation is over before it touches anything. People don't.
enum Impatience {
    nonisolated(unsafe) static var isOn = false
    nonisolated(unsafe) private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        guard let type = NSClassFromString("XCUIApplicationProcess") else { return }
        for name in ["waitForQuiescenceIncludingAnimationsIdle:", "waitForQuiescenceIncludingAnimationsIdle:isPreEvent:"] {
            let selector = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(type, selector) else { continue }
            let original = method_getImplementation(method)
            if name.hasSuffix("isPreEvent:") {
                typealias Wait = @convention(c) (AnyObject, Selector, Bool, Bool) -> Void
                let block: @convention(block) (AnyObject, Bool, Bool) -> Void = { me, a, b in if !isOn { unsafeBitCast(original, to: Wait.self)(me, selector, a, b) } }
                method_setImplementation(method, imp_implementationWithBlock(block))
            } else {
                typealias Wait = @convention(c) (AnyObject, Selector, Bool) -> Void
                let block: @convention(block) (AnyObject, Bool) -> Void = { me, a in if !isOn { unsafeBitCast(original, to: Wait.self)(me, selector, a) } }
                method_setImplementation(method, imp_implementationWithBlock(block))
            }
        }
    }
}
