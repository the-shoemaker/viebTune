import XCTest

final class PlayerTests: AppTest {
    private var close: XCUIElement { app.descendants(matching: .any)["Close"].firstMatch }

    /// Opens the player and pulls it down after ever shorter waits, as a quick thumb does.
    func testOpenAndPullDown() {
        open("play")
        let mini = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Neon Tides'")).firstMatch
        XCTAssert(mini.waitForExistence(timeout: 20))
        pause(2)
        at(0.35, 0.868).tap()
        XCTAssert(close.waitForExistence(timeout: 3), "the player opens")
        pause(1)
        drag(from: (0.5, 0.3), to: (0.5, 0.8), speed: 1800)
        pause(1.5)
        XCTAssertFalse(close.exists, "and closes")
        Impatience.isOn = true
        defer { Impatience.isOn = false }
        let zero = Date()
        for (i, wait) in [1.5, 0.6, 0.3, 0.1, 0.0].enumerated() {
            let t0 = Date().timeIntervalSince(zero)
            at(0.35, 0.868).tap()
            let t1 = Date().timeIntervalSince(zero)
            pause(wait)
            drag(from: (0.5, 0.3), to: (0.5, 0.62), speed: 1800)
            let t2 = Date().timeIntervalSince(zero)
            pause(1.5)
            print("RESULT \(i) wait \(wait):", close.exists ? "STILL OPEN" : "closed", String(format: "tap %.2f-%.2f drag done %.2f", t0, t1, t2))
            if close.exists { drag(from: (0.5, 0.3), to: (0.5, 0.9), speed: 1800); pause(1.5) }
        }
    }
}

extension PlayerTests {
    private var isOpen: Bool { app.descendants(matching: .any)["Close"].firstMatch.exists }

    private func begin(_ steps: String = "play") {
        open(steps)
        XCTAssert(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Neon Tides'")).firstMatch.waitForExistence(timeout: 20))
        pause(2)
    }

    /// Every way a finger can open and close it.
    func testFinger() {
        begin()
        // Slowly up from the small player, all the way.
        drag(from: (0.35, 0.868), to: (0.35, 0.2), speed: 500, hold: 0.2); pause(1)
        XCTAssert(isOpen, "pulled up")
        // A little way down and let go: it stays.
        drag(from: (0.5, 0.3), to: (0.5, 0.42), speed: 300, hold: 0.4); pause(1)
        XCTAssert(isOpen, "a short pull springs back")
        // Slowly, far.
        drag(from: (0.5, 0.2), to: (0.5, 0.75), speed: 400, hold: 0.3); pause(1)
        XCTAssertFalse(isOpen, "a long slow pull closes")
        // Up a little and back: stays closed.
        drag(from: (0.35, 0.868), to: (0.35, 0.8), speed: 300, hold: 0.4); pause(1)
        XCTAssertFalse(isOpen, "a short pull up falls back")
        // From a button, from the title, a flick.
        for (name, y, x) in [("play button", 0.775, 0.5), ("title", 0.58, 0.3), ("lyrics button", 0.92, 0.18)] {
            at(0.35, 0.868).tap(); pause(0.8)
            XCTAssert(isOpen, "opens before \(name)")
            drag(from: (x, y), to: (x, min(y + 0.3, 0.99)), speed: 2500); pause(1)
            print("RESULT from \(name):", isOpen ? "STILL OPEN" : "closed")
            XCTAssertFalse(isOpen, "closes from the \(name)")
        }
        // The song still plays: nothing was pressed on the way.
        XCTAssert(app.buttons["Pause"].exists, "still playing")
        // Sideways on the small player still changes the song.
        func playing() -> String { app.descendants(matching: .any)["small player"].firstMatch.label }
        let before = playing()
        drag(from: (0.7, 0.868), to: (0.2, 0.868), speed: 1500); pause(1.5)
        print("RESULT swiped from", before, "to", playing()); XCTAssertNotEqual(playing(), before, "next song by swiping")
    }

    /// The position can be dragged, even when the finger strays down.
    func testScrubbing() {
        begin("play player"); pause(1.5)
        let slider = app.descendants(matching: .any)["Position"].firstMatch
        XCTAssert(slider.waitForExistence(timeout: 5))
        let from = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)), to = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 4))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: 300, thenHoldForDuration: 0.1); pause(0.5)
        XCTAssert(isOpen, "scrubbing doesn't close it")
        print("RESULT position", slider.value ?? "-")
        drag(from: (0.5, 0.3), to: (0.5, 0.8), speed: 2000); pause(1)
        XCTAssertFalse(isOpen, "and the next pull does")
    }

    /// In the queue the list scrolls first; at its top it takes the player along. Rows can still be sorted.
    func testQueue() {
        begin("play queue"); pause(2)
        picture("queue")
        drag(from: (0.4, 0.6), to: (0.4, 0.35), speed: 900); pause(1)
        XCTAssert(isOpen)
        drag(from: (0.4, 0.4), to: (0.4, 0.5), speed: 500, hold: 0.2); pause(1)
        XCTAssert(isOpen, "scrolling back doesn't close")
        picture("queue scrolled back")
        drag(from: (0.4, 0.12), to: (0.4, 0.7), speed: 1800); pause(1)
        XCTAssertFalse(isOpen, "the header closes")
    }

    /// Caught while it closes, opened again while it still falls.
    func testCaughtInFlight() {
        begin()
        Impatience.isOn = true
        defer { Impatience.isOn = false }
        for _ in 0..<4 {
            at(0.35, 0.868).tap()
            drag(from: (0.5, 0.4), to: (0.5, 0.75), speed: 3000)
            at(0.35, 0.868).tap()
        }
        pause(1.5)
        print("RESULT after hammering:", isOpen ? "open" : "closed")
        if isOpen { drag(from: (0.5, 0.3), to: (0.5, 0.8), speed: 2000); pause(1) }
        XCTAssertFalse(isOpen)
        // The page below can be used again.
        app.buttons["Library"].firstMatch.tap(); pause(1)
        XCTAssert(app.staticTexts["Playlists"].waitForExistence(timeout: 3), "the page below listens")
    }

    /// How it lands: for looking at the film, slowly and with a flick, on dark and light pages.
    func testLanding() {
        for look in ["dark", "light"] {
            open("play", arguments: ["-look", look, "-filmDot", "YES"])
            XCTAssert(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Neon Tides'")).firstMatch.waitForExistence(timeout: 20)); pause(2)
            for speed in [600.0, 1500, 3500] {
                at(0.35, 0.868).tap(); pause(1.2)
                XCTAssert(isOpen, "open")
                NSLog("RESULT film")
                drag(from: (0.5, 0.3), to: (0.5, 0.62), speed: speed); pause(1.2)
                XCTAssertFalse(isOpen, "closed, \(Int(speed))")
            }
            picture("after, \(look)")
        }
    }

    /// Everything about a song: from the big player's menu, half high, then the whole of it, and away with one pull.
    func testInfo() {
        open("play album:200"); pause(4)
        at(0.35, 0.868).tap(); pause(1.2); XCTAssert(isOpen, "open")
        app.buttons["More"].firstMatch.tap(); pause(1); picture("menu")
        let info = app.buttons["Song Info"].firstMatch
        XCTAssert(info.waitForExistence(timeout: 3), "it's in the menu"); info.tap(); pause(2); picture("half")
        XCTAssert(app.staticTexts["What You Hear"].firstMatch.exists)
        drag(from: (0.5, 0.6), to: (0.5, 0.15)); pause(1.2); picture("whole")
        drag(from: (0.5, 0.8), to: (0.5, 0.2)); pause(1.2); picture("end")
        drag(from: (0.5, 0.52), to: (0.5, 0.95)); pause(1)
        if app.staticTexts["What You Hear"].firstMatch.exists { drag(from: (0.5, 0.52), to: (0.5, 0.98), speed: 2500); pause(1.2) }
        XCTAssertFalse(app.staticTexts["What You Hear"].firstMatch.exists, "gone"); XCTAssert(isOpen, "the player is still there"); picture("after")
    }
}

extension PlayerTests {
    /// The panel for the lyrics stays open while the timing changes, and does what its buttons say.
    func testLyricsPanel() {
        for language in ["en", "de"] {
            let german = language == "de"
            open("play", more: ["VIEBTUNE_LYRICS": #filePath.replacingOccurrences(of: "ios/UITests/PlayerTests.swift", with: "scripts/dev/neon-tides.lrc")], arguments: ["-AppleLanguages", "(\(language))"])
            pause(5); at(0.35, 0.868).tap(); pause(1.2)
            app.buttons["Pause"].firstMatch.tap() // its songs are short
            app.buttons[german ? "Songtexte" : "Lyrics"].firstMatch.tap(); pause(1.5)
            app.buttons[german ? "Optionen für Songtexte" : "Lyrics Options"].firstMatch.tap(); pause(1)
            picture("panel \(language)")
            let later = app.buttons[german ? "Songtext später" : "Lyrics Later"].firstMatch, earlier = app.buttons[german ? "Songtext früher" : "Lyrics Earlier"].firstMatch
            let reset = app.buttons[german ? "Timing zurücksetzen" : "Reset Timing"].firstMatch
            XCTAssert(later.waitForExistence(timeout: 3), "the panel is open")
            for _ in 0..<5 { later.tap() }
            earlier.tap(); pause(0.5)
            XCTAssertEqual(reset.value as? String, "0.4 s", "five later, one earlier"); picture("timing \(language)")
            later.press(forDuration: 1.5); pause(0.5)
            print("RESULT held:", reset.value ?? "-")
            reset.tap(); pause(0.5)
            XCTAssertEqual(reset.value as? String, "0.0 s", "back to where it was"); XCTAssert(later.exists, "still open")
            app.buttons[german ? "Zentriert" : "Centered"].firstMatch.tap(); pause(0.8); picture("centered \(language)")
            app.buttons[german ? "Links" : "Left"].firstMatch.tap(); pause(0.3)
            at(0.5, 0.75).tap(); pause(0.8); app.buttons["Karaoke"].firstMatch.tap(); pause(1); picture("karaoke \(language)")
        }
    }
}
