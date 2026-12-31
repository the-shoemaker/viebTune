import XCTest

/// The watch app, pressed and turned like on a wrist.
final class WatchTests: XCTestCase {
    private let app = XCUIApplication()
    private func pause(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    private func picture(_ name: String) { let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot) }
    private var log: String { (try? String(contentsOf: URL(string: "http://127.0.0.1:32499/test/log")!, encoding: .utf8)) ?? "" }

    private func open(_ more: [String: String] = [:]) {
        _ = try? Data(contentsOf: URL(string: "http://127.0.0.1:32499/test/reset")!)
        app.launchEnvironment = ["VIEBTUNE_SERVER": "http://127.0.0.1:32499"].merging(more) { $1 }
        app.launch()
    }
    /// A bit further down, or up again.
    private func drag(up: Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.75 : 0.4)), to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.4 : 0.75))
        from.press(forDuration: 0.02, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1); pause(0.2)
    }
    /// Scrolls until it's on the screen: down first, then back up.
    @discardableResult private func press(_ name: String, prefix: Bool = false) -> Bool {
        let found = app.buttons.matching(NSPredicate(format: prefix ? "label BEGINSWITH %@" : "label == %@", name)).firstMatch
        for turn in 0..<24 { if found.exists, found.isHittable { found.tap(); return true }; drag(up: turn < 12) }
        XCTFail("no \(name)"); picture("no " + name); return false
    }

    func testListening() {
        open()
        XCTAssert(app.buttons["Albums"].waitForExistence(timeout: 20)); pause(1)
        press("Albums"); pause(1); press("Glass Harbour", prefix: true); pause(1.5); picture("album")
        app.swipeUp(velocity: .slow); pause(0.6); picture("songs")
        let start = Date()
        app.cells.element(boundBy: 3).tap()
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 10)); print("RESULT playing after", Date().timeIntervalSince(start)); pause(1.5); picture("player")
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.2, velocity: 1); picture("volume"); pause(1); picture("volume later")
        app.buttons["Next"].tap(); pause(1.5); picture("next")
        app.buttons["Pause"].tap(); XCTAssert(app.buttons["Play"].waitForExistence(timeout: 3)); app.buttons["Play"].tap()
        let place = app.descendants(matching: .any)["Position"].firstMatch
        print("RESULT before", place.value ?? "-"); place.tap(); pause(0.3); picture("moving"); XCUIDevice.shared.rotateDigitalCrown(delta: 0.1, velocity: 2); print("RESULT turned", place.value ?? "-"); picture("turned"); pause(2.5); print("RESULT after", place.value ?? "-"); picture("moved")
        app.buttons["Queue"].tap(); pause(1); picture("queue")
        app.navigationBars.buttons.element(boundBy: 0).tap(); pause(0.8)
        app.buttons["More"].firstMatch.tap(); pause(1); picture("more"); app.swipeUp(velocity: .slow); pause(0.5); picture("more 2"); app.swipeUp(velocity: .slow); pause(0.5); picture("more 3")
        press("Go to Album", prefix: true); pause(1.5); picture("back on the album")
        print("RESULT log", log.suffix(300))
    }

    /// Held for a moment, everything has a menu. A short press still does what it says.
    func testMenus() {
        open(["VIEBTUNE_TOUR": ""])
        func named(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch }
        func comesUp(_ what: String) { XCTAssert(app.buttons["Play Next"].firstMatch.waitForExistence(timeout: 3), "no menu for " + what); pause(0.6); picture(what) }
        XCTAssert(app.buttons["Albums"].waitForExistence(timeout: 20)); pause(1.5); picture("home")
        drag(up: true); pause(0.7); picture("home 2")
        press("Albums"); pause(1)
        named("Glass Harbour").press(forDuration: 0.8); comesUp("album in a list")
        app.buttons["Play Next"].firstMatch.tap(); pause(1.5); picture("comes next")
        named("Neon Tides").press(forDuration: 0.8); comesUp("another")
        app.buttons["Add to Queue"].firstMatch.tap(); pause(5)
        named("Glass Harbour").tap(); pause(1.5); picture("album"); XCTAssert(app.buttons["Shuffle"].firstMatch.exists)
        app.swipeUp(velocity: .slow); pause(0.8); picture("songs")
        named("5").press(forDuration: 0.8); comesUp("song")
        app.buttons["Add to Queue"].firstMatch.tap(); pause(1)
        named("4").tap(); XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 10)); pause(1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24)).tap(); pause(1); picture("bare"); XCTAssertFalse(app.buttons["Next"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap(); pause(1); XCTAssert(app.buttons["Next"].exists)
        app.buttons["Queue"].tap(); pause(1); picture("queue")
        func last() -> XCUIElement { app.cells.allElementsBoundByIndex.last { $0.isHittable && $0.frame.maxY < app.frame.maxY } ?? app.cells.firstMatch }
        drag(up: true); last().press(forDuration: 0.8); comesUp("in the queue"); press("Remove from Queue"); pause(1); picture("removed")
        last().swipeLeft(); pause(0.6); picture("queue swiped")
        app.buttons["Remove"].firstMatch.tap(); pause(1); picture("queue removed"); XCTAssertEqual(app.state, .runningForeground)
    }

    func testDownloading() {
        open()
        XCTAssert(app.buttons["Albums"].waitForExistence(timeout: 20)); pause(1)
        press("Albums"); pause(1); press("Neon Tides", prefix: true); pause(1)
        press("Download"); pause(0.5); picture("loading")
        XCTAssert(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Downloaded'")).firstMatch.waitForExistence(timeout: 40)); picture("here")
        app.navigationBars.buttons.element(boundBy: 0).tap(); pause(0.8); app.navigationBars.buttons.element(boundBy: 0).tap(); pause(0.8)
        press("Settings"); pause(0.8); press("Storage", prefix: true); pause(1); picture("storage")
        app.swipeUp(velocity: .slow); pause(0.5)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Neon Tides'")).firstMatch
        row.swipeLeft(); pause(0.8); picture("swiped"); app.buttons["Remove"].firstMatch.tap(); pause(1.2); picture("removed")
    }
}
