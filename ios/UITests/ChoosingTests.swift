import XCTest

/// Several songs at once, the radio and the sleep timer, the way a finger gets to them.
final class ChoosingTests: AppTest {
    /// Songs of the album "Neon Tides".
    private func row(_ title: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS '0:24'", title)).firstMatch }
    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private var count: String { app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'song' OR label ENDSWITH 'songs'")).allElementsBoundByIndex.map(\.label).joined(separator: " | ") }

    func testChoosing() {
        open("album:200 play"); XCTAssert(row("Lanterns Out").waitForExistence(timeout: 20)); pause(3)
        drag(from: (0.5, 0.65), to: (0.5, 0.25)); pause(1)
        row("Lanterns Out").press(forDuration: 0.9); pause(1); picture("menu")
        XCTAssert(button("Start Radio").exists, "radio in the menu")
        let select = button("Select")
        if !select.isHittable { drag(from: (0.5, 0.6), to: (0.5, 0.35)); pause(0.6) }
        picture("menu, further down")
        select.tap(); pause(1.2); picture("one chosen")
        XCTAssert(button("Done").exists, "the bar is there")
        row("Signal Fires").tap(); pause(0.4); row("Soft Machines").tap(); pause(0.6); picture("three chosen")
        print("RESULT", count)
        XCTAssert(count.contains("3 songs"), count)
        // A swipe across a row does nothing now.
        let r = row("Signal Fires"); r.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.01, thenDragTo: r.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))); pause(0.8)
        XCTAssert(count.contains("3 songs"), "after a swipe: " + count)
        // The dots in the bar, left of its cross.
        button("Done").coordinate(withNormalizedOffset: CGVector(dx: -0.5, dy: 0.5)).tap(); pause(1); picture("what to do")
        XCTAssert(button("Select All").exists && button("Add to Playlist").exists, "the bar's menu"); button("Select All").tap(); pause(0.8); picture("all")
        XCTAssert(count.contains("6 songs"), count)
        button("Add to Queue").tap(); pause(1); picture("queued")
        XCTAssertFalse(button("Done").exists, "over")
        // Leaving the page ends it as well.
        row("Lanterns Out").press(forDuration: 0.9); pause(1)
        if !select.isHittable { drag(from: (0.5, 0.6), to: (0.5, 0.35)); pause(0.6) }
        select.tap(); pause(1); app.navigationBars.buttons.element(boundBy: 0).tap(); pause(1.5)
        XCTAssertFalse(button("Done").exists, "gone with the page"); picture("back")
    }

    func testSleepAndRadio() {
        open("play player"); pause(6)
        button("More").tap(); pause(1); picture("player menu")
        let sleep = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sleep Timer'")).firstMatch
        XCTAssert(sleep.exists, "sleep timer"); sleep.tap(); pause(1); picture("sleep timer")
        button("In 30 Minutes").tap(); pause(1); picture("set")
        button("More").tap(); pause(1); picture("menu with the time")
        XCTAssert(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Stops at'")).firstMatch.exists, "says when")
        button("Start Radio").tap(); pause(2.5); button("Queue").tap(); pause(1.5); picture("radio queue")
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Radio: '")).firstMatch.exists, "named in the queue")
    }

    func testPicture() {
        open("playlists edit"); pause(7); picture("editor")
        let change = app.descendants(matching: .any)["Change Picture"].firstMatch
        XCTAssert(change.waitForExistence(timeout: 5)); change.tap(); pause(4); picture("photos")
        // The newest one.
        at(0.17, 0.5).tap(); pause(3); picture("chosen")
        button("Done").tap(); pause(3); picture("saved")
    }
}
