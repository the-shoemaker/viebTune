import XCTest

/// What the iPhone shows of the watch. The watch itself is pretended: only one simulator runs at a time.
final class WatchPageTests: AppTest {
    private func anything(_ text: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }

    func testPage() {
        open("settings:watch", more: ["VIEBTUNE_WATCH": NSTemporaryDirectory()]); XCTAssert(anything("On the Watch").waitForExistence(timeout: 20)); pause(1); picture("page")
        app.buttons["Remove"].firstMatch.tap(); pause(1); picture("asked")
    }
    func testMenu() {
        open("tab:home", more: ["VIEBTUNE_WATCH": NSTemporaryDirectory()], arguments: ["-AppleLanguages", "(de)", "-AppleLocale", "de_CH"]); pause(3); picture("start")
        func choose(_ title: String) -> Bool {
            // Not the notice, which has the name in quotes.
            app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Northern Static")).firstMatch.press(forDuration: 0.9); pause(1); picture("menu")
            let item = app.buttons[title].firstMatch
            guard item.waitForExistence(timeout: 3) else { return false }
            item.tap(); pause(2); picture("told"); return true
        }
        // The pretend watch keeps what an earlier run chose: then it's removed first.
        if !choose("Auf Apple Watch laden") {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.3)).tap(); pause(1)
            XCTAssert(choose("Von Apple Watch entfernen")); XCTAssert(choose("Auf Apple Watch laden"))
        }
        XCTAssert(choose("Von Apple Watch entfernen"))
    }
}
