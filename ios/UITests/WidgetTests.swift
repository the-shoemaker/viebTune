import XCTest

/// Real widgets on the Home Screen: added like a person does it, then pressed.
final class WidgetTests: AppTest {
    private let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private func anything(_ text: String) -> XCUIElement { home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }

    /// `swipes`: how far to the side the size is in the gallery.
    private func addWidget(page: Int) {
        XCUIDevice.shared.press(.home); pause(1.5)
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 1.6); pause(1)
        picture("jiggle")
        let edit = home.buttons["Edit"].firstMatch
        XCTAssert(edit.waitForExistence(timeout: 5)); edit.tap(); pause(0.8)
        home.buttons["Add Widget"].firstMatch.tap(); pause(2); picture("gallery")
        let search = home.searchFields.firstMatch
        XCTAssert(search.waitForExistence(timeout: 8)); search.tap(); search.typeText("viebTune"); pause(2); picture("found")
        home.cells.matching(NSPredicate(format: "label CONTAINS 'viebTune'")).firstMatch.tap(); pause(2)
        for _ in 0..<page { home.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).press(forDuration: 0.01, thenDragTo: home.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)), withVelocity: 1500, thenHoldForDuration: 0); pause(0.9) }
        picture("offered")
        home.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch.tap(); pause(1.5)
        XCUIDevice.shared.press(.home); pause(2); picture("placed")
    }

    func testAdding() {
        open("play:200"); pause(8)
        addWidget(page: 1)
        print("RESULT", home.buttons.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty })
    }

    private func button(_ label: String) -> XCUIElement { home.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch }
    /// Runs along while the app is in the background, and its buttons work from there.
    func testPressing() {
        open("play:200"); pause(8)
        XCUIDevice.shared.press(.home); pause(2)
        if !button("Previous").exists { addWidget(page: 2) }
        XCTAssert(button("Pause").waitForExistence(timeout: 30), "it knows that music plays"); picture("plays")
        button("Pause").tap(); XCTAssert(button("Play").waitForExistence(timeout: 6), "pauses"); picture("paused")
        button("Play").tap(); XCTAssert(button("Pause").waitForExistence(timeout: 6), "plays")
        button("Next").tap(); pause(3); picture("next")
        button("Favorite").tap(); pause(3); picture("favorite")
        print("RESULT log", (try? String(contentsOf: URL(string: "http://127.0.0.1:32499/test/log")!, encoding: .utf8))?.suffix(400) ?? "")
    }

    private var log: String { (try? String(contentsOf: URL(string: "http://127.0.0.1:32499/test/log")!, encoding: .utf8)) ?? "" }
    /// A cover plays its album, also when the app was closed for good.
    func testCovers() {
        open("tab:home"); pause(9)
        XCUIDevice.shared.press(.home); pause(2)
        if !button("Neon Tides").exists { addWidget(page: 4) }
        XCTAssert(button("Copper Rain").waitForExistence(timeout: 30), "it shows covers"); pause(2); picture("shelf")
        app.terminate(); pause(2)
        _ = try? Data(contentsOf: URL(string: "http://127.0.0.1:32499/test/reset")!)
        let start = Date()
        button("Copper Rain").tap()
        while !log.contains("playing"), Date().timeIntervalSince(start) < 25 { pause(0.3) }
        print("RESULT after", Date().timeIntervalSince(start), "log", log.suffix(200))
        XCTAssert(log.contains("playing"), "music plays")
        XCTAssertNotEqual(app.state, .runningForeground, "the app stays in the background"); pause(2); picture("playing")
    }
    /// Another button, chosen in the widget's settings, and it leads right to the speakers.
    func testSpeakers() {
        open("play:200"); pause(8)
        XCUIDevice.shared.press(.home); pause(2)
        if !button("Previous").exists { addWidget(page: 2) }
        XCTAssert(button("Pause").waitForExistence(timeout: 30))
        home.staticTexts.matching(NSPredicate(format: "label == 'Next Songs'")).firstMatch.press(forDuration: 1.3); pause(1); picture("menu")
        home.buttons["Edit Widget"].firstMatch.tap(); pause(2); picture("settings")
        XCTAssert(anything("Extra Button").waitForExistence(timeout: 15)); pause(1.5)
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.77, dy: 0.518)).tap(); pause(1.2); picture("choices")
        if !anything("Speaker").waitForExistence(timeout: 12) { picture("stuck"); print("RESULT stuck", home.debugDescription.suffix(6000)) }
        anything("Speaker").tap(); pause(1); picture("chosen")
        XCUIDevice.shared.press(.home); pause(3); picture("changed")
        button("Speaker").tap()
        XCTAssert(app.wait(for: .runningForeground, timeout: 10)); pause(3.5); picture("speakers")
    }
    /// The Lock Screen's sizes, with texts of every length.
    func testLock() { open("play:200 locktour"); pause(12); picture("lock"); app.swipeUp(); pause(1); picture("lock2") }
    /// All in one colour, or clear: the system draws the widgets without their ground.
    func testTinted() {
        open("play:200"); pause(8)
        XCUIDevice.shared.press(.home); pause(2)
        for (look, x) in [("Tinted", 0.83), ("Default", 0.14)] {
            home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.79)).press(forDuration: 1.8); pause(1.5)
            home.buttons["Edit"].firstMatch.tap(); pause(0.8); home.buttons["Customize"].firstMatch.tap(); pause(1.5)
            // The sheet is taller while a colour can be chosen in it.
            home.coordinate(withNormalizedOffset: CGVector(dx: x, dy: look == "Default" ? 0.65 : 0.9)).tap(); pause(2)
            XCUIDevice.shared.press(.home); pause(1); XCUIDevice.shared.press(.home); pause(2.5); picture(look)
        }
    }
}
