import XCTest

/// Several songs at once, the radio and the sleep timer, the way a finger gets to them.
final class ChoosingTests: AppTest {
    /// Songs of the album "Neon Tides".
    private func row(_ title: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS '0:24'", title)).firstMatch }
    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private var count: String { app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'song' OR label ENDSWITH 'songs'")).allElementsBoundByIndex.map(\.label).joined(separator: " | ") }

    /// From the big player to the song in its album, and to another one while the album is open. Needs an album longer than the screen: mock-plex.py --songs 16.
    func testSongWay() {
        open("album:200"); XCTAssert(row("Lanterns Out").waitForExistence(timeout: 20)); pause(2)
        drag(from: (0.5, 0.7), to: (0.5, 0.2)); pause(1); row("Undertow").tap(); pause(1.5)
        app.buttons.matching(identifier: "BackButton").firstMatch.tap(); pause(1.5); picture("home")
        for title in ["first", "again"] {
            app.descendants(matching: .any)["small player"].firstMatch.tap(); pause(1.5); picture("player \(title)")
            at(0.35, 0.584).tap()
            pause(1.7); picture("song \(title)"); pause(2); picture("afterwards \(title)")
            XCTAssert(row("Undertow").exists && row("Undertow").isHittable, "the song is in sight")
            if title == "first" { drag(from: (0.5, 0.3), to: (0.5, 0.8)); pause(1) }
        }
    }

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

    /// Two fingers across the list, as in Apple's own.
    func testTwoFingers() {
        open("album:200 play"); XCTAssert(row("Lanterns Out").waitForExistence(timeout: 20)); pause(3)
        drag(from: (0.5, 0.65), to: (0.5, 0.25)); pause(1); picture("before")
        let height = app.frame.height
        func middle(_ title: String) -> Double { row(title).frame.midY / height }
        let first = "Lanterns Out", second = row("Signal Fires").frame.midY, step = (second - row(first).frame.midY) / height
        let from = middle(first), playing = app.descendants(matching: .any)["small player"].firstMatch.label
        // Down over three songs.
        twoFingers(through: [(0.4, from), (0.4, from + step * 2)]); pause(0.8); picture("three")
        XCTAssert(button("Done").exists, "the bar is there"); XCTAssert(count.contains("3 songs"), count)
        // Soon enough: the song is only 24 seconds long, then the next one comes by itself.
        XCTAssertEqual(app.descendants(matching: .any)["small player"].firstMatch.label, playing, "no song was started by it")
        XCTAssertEqual(middle(first), from, accuracy: 0.01, "the page stayed where it was")
        // Starting on a chosen one takes out.
        twoFingers(through: [(0.4, from + step), (0.4, from + step * 2)]); pause(0.8)
        XCTAssert(count.contains("1 song"), "two taken out: " + count)
        // On, and part of the way back.
        twoFingers(through: [(0.4, from + step), (0.4, from + step * 3), (0.4, from + step)]); pause(0.8)
        XCTAssert(count.contains("2 songs"), "back again: " + count)
        // One finger still scrolls, and a tap still chooses.
        row("Soft Machines").tap(); pause(0.5); XCTAssert(count.contains("3 songs"), "after a tap: " + count)
        drag(from: (0.4, from + step), to: (0.4, from + step + 0.15)); pause(0.8)
        XCTAssertNotEqual(middle(first), from, accuracy: 0.02, "one finger scrolls"); XCTAssert(count.contains("3 songs"), "after scrolling: " + count)
        button("Done").tap(); pause(0.8); XCTAssertFalse(button("Done").exists, "over")
    }

    /// Held at the edge, a long list scrolls along.
    func testTwoFingersFar() {
        open("playlist:802 play"); pause(6); picture("long list")
        drag(from: (0.5, 0.65), to: (0.5, 0.25)); pause(1)
        twoFingers(through: [(0.4, 0.4), (0.4, 0.8)], seconds: 0.6, hold: 2.5); pause(0.8); picture("far down")
        print("RESULT", count)
        let songs = Int(count.split(separator: " ").first ?? "") ?? 0
        XCTAssertGreaterThan(songs, 9, "more than fits between the two places")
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
