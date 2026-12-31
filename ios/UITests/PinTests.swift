import XCTest

/// Pins as a shelf on Home, where there's no sidebar.
final class PinTests: AppTest {
    private func anything(_ text: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }

    func testPins() {
        open("pins"); XCTAssert(app.buttons["Pinned"].firstMatch.waitForExistence(timeout: 20)); pause(2); picture("shelf")
        app.buttons["Pinned"].firstMatch.tap(); XCTAssert(app.buttons["Done"].waitForExistence(timeout: 5)); pause(1); picture("sheet")
        let names = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unpin'")).allElementsBoundByIndex.map(\.label)
        print("RESULT", names)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unpin'")).firstMatch.tap(); pause(1); picture("one-less")
        app.buttons["Done"].tap(); pause(1); picture("after")
        // From the menu of something on another page.
        open("albums"); pause(3); at(0.27, 0.45).press(forDuration: 0.9); pause(1)
        for _ in 0..<2 where !app.buttons["Pin to Home"].isHittable { drag(from: (0.5, 0.75), to: (0.5, 0.4)); pause(0.6) }
        picture("menu"); app.buttons["Pin to Home"].tap(); pause(0.8); picture("pinned")
        XCTAssert(anything("is on Home now").exists)
    }
}
