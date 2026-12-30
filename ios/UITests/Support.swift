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

/// Two fingers side by side. XCUITest only knows pinching and tapping with two.
extension AppTest {
    /// Through all the points, given in parts of the screen, then holding still before both leave.
    func twoFingers(through points: [(Double, Double)], seconds: Double = 0.8, hold: Double = 0) {
        guard let pathType = NSClassFromString("XCPointerEventPath") as? NSObject.Type, let recordType = NSClassFromString("XCSynthesizedEventRecord") as? NSObject.Type else { return XCTFail("no way to touch with two fingers") }
        let size = app.frame.size
        typealias Start = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<NSObject>
        typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
        func call<T>(_ object: NSObject, _ name: String, as type: T.Type) -> (T, Selector) { let s = NSSelectorFromString(name); return (unsafeBitCast(object.method(for: s), to: type), s) }

        typealias Named = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<NSObject>
        let blank = recordType.perform(NSSelectorFromString("alloc")).takeUnretainedValue() as! NSObject
        let (named, namedS) = call(blank, "initWithName:interfaceOrientation:", as: Named.self)
        let record = named(blank, namedS, "two fingers", 1).takeUnretainedValue()
        for side in [-28.0, 28] {
            func point(_ p: (Double, Double)) -> CGPoint { CGPoint(x: size.width * p.0 + side, y: size.height * p.1) }
            let raw = pathType.perform(NSSelectorFromString("alloc")).takeUnretainedValue() as! NSObject
            let (start, startS) = call(raw, "initForTouchAtPoint:offset:", as: Start.self)
            let path = start(raw, startS, point(points[0]), 0).takeUnretainedValue()
            let (move, moveS) = call(path, "moveToPoint:atOffset:", as: Move.self)
            var at = 0.1
            for (a, b) in zip(points, points.dropFirst()) {
                for i in 1...30 { let x = Double(i) / 30; at += seconds / 30; move(path, moveS, point((a.0 + (b.0 - a.0) * x, a.1 + (b.1 - a.1) * x)), at) }
            }
            let (lift, liftS) = call(path, "liftUpAtOffset:", as: Lift.self)
            lift(path, liftS, at + 0.05 + hold)
            record.perform(NSSelectorFromString("addPointerEventPath:"), with: path)
        }
        typealias Send = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
        let (send, sendS) = call(record, "synthesizeWithError:", as: Send.self)
        var problem: NSError?
        XCTAssert(send(record, sendS, &problem), problem?.localizedDescription ?? "the two fingers were sent")
    }
}

/// One finger after the other, as fast as people are. Taps XCUITest sends one by one come most of a second apart.
extension AppTest {
    struct Touch { var at: Double, from: (Double, Double), to: (Double, Double)? = nil, seconds = 0.04 }
    /// When (in seconds from now), where, and where to, all in parts of the screen. One by one: put together, the system leaves out the time between them.
    func touches(_ all: [Touch]) {
        let start = Date()
        for one in all {
            let wait = one.at - Date().timeIntervalSince(start)
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            touch(one)
        }
    }
    private func touch(_ one: Touch) {
        guard let pathType = NSClassFromString("XCPointerEventPath") as? NSObject.Type, let recordType = NSClassFromString("XCSynthesizedEventRecord") as? NSObject.Type else { return XCTFail("no way to send touches") }
        let size = app.frame.size
        typealias Start = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<NSObject>
        typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
        typealias Named = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<NSObject>
        typealias Send = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
        func call<T>(_ object: NSObject, _ name: String, as type: T.Type) -> (T, Selector) { let s = NSSelectorFromString(name); return (unsafeBitCast(object.method(for: s), to: type), s) }
        func point(_ p: (Double, Double)) -> CGPoint { CGPoint(x: size.width * p.0, y: size.height * p.1) }
        let blank = recordType.perform(NSSelectorFromString("alloc")).takeUnretainedValue() as! NSObject
        let (named, namedS) = call(blank, "initWithName:interfaceOrientation:", as: Named.self)
        let record = named(blank, namedS, "touches", 1).takeUnretainedValue()
        do {
            let raw = pathType.perform(NSSelectorFromString("alloc")).takeUnretainedValue() as! NSObject
            let (start, startS) = call(raw, "initForTouchAtPoint:offset:", as: Start.self)
            let path = start(raw, startS, point(one.from), 0).takeUnretainedValue()
            if let to = one.to {
                let (move, moveS) = call(path, "moveToPoint:atOffset:", as: Move.self)
                for i in 1...12 { let x = Double(i) / 12; move(path, moveS, point((one.from.0 + (to.0 - one.from.0) * x, one.from.1 + (to.1 - one.from.1) * x)), one.seconds * x) }
            }
            let (lift, liftS) = call(path, "liftUpAtOffset:", as: Lift.self)
            lift(path, liftS, one.seconds)
            record.perform(NSSelectorFromString("addPointerEventPath:"), with: path)
        }
        let (send, sendS) = call(record, "synthesizeWithError:", as: Send.self)
        var problem: NSError?
        XCTAssert(send(record, sendS, &problem), problem?.localizedDescription ?? "the touches were sent")
    }
}
