import XCTest

/// The wide player and the sidebar on an iPad. Give scripts/test-ios.sh an iPad for these.
final class PadTests: AppTest {
    private var isOpen: Bool { app.descendants(matching: .any)["Close"].firstMatch.exists }
    private var bar: XCUIElement { app.descendants(matching: .any)["small player"].firstMatch }

    private func begin(_ way: UIDeviceOrientation) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only on an iPad")
        XCUIDevice.shared.orientation = way
        open("play")
        XCTAssert(bar.waitForExistence(timeout: 20)); pause(3)
    }
    private func close() { drag(from: (0.4, 0.2), to: (0.4, 0.75), speed: 1500); pause(1.2); XCTAssertFalse(isOpen, "pulled down again") }

    private func everything(_ way: UIDeviceOrientation, _ name: String) throws {
        try begin(way)
        picture("\(name) bar")
        // Song, lyrics and queue each open the big player where they say.
        bar.tap(); pause(1); picture("\(name) player"); XCTAssert(isOpen, "the song opens the player"); close()
        app.buttons["Lyrics"].firstMatch.tap(); pause(1.2); XCTAssert(isOpen, "lyrics"); picture("\(name) lyrics"); close()
        app.buttons["Queue"].firstMatch.tap(); pause(1.2); XCTAssert(isOpen, "queue"); picture("\(name) queue")
        drag(from: (0.25, 0.05), to: (0.25, 0.7), speed: 1500); pause(1.2); XCTAssertFalse(isOpen, "closes from the queue")
        // The controls work without opening anything.
        app.buttons["Pause"].firstMatch.tap(); pause(0.6); XCTAssert(app.buttons["Play"].firstMatch.exists, "paused"); XCTAssertFalse(isOpen)
        let slider = app.descendants(matching: .any)["Position"].firstMatch
        let from = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)), to = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)), song = bar.label
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: 300, thenHoldForDuration: 0.1); pause(0.6)
        print("RESULT position", slider.value ?? "-", slider.frame); XCTAssertFalse(isOpen, "scrubbing doesn't open it"); XCTAssertEqual(bar.label, song, "nor change the song")
        app.buttons["Next"].firstMatch.tap(); pause(1); XCTAssertNotEqual(bar.label, song, "next")
        // Pulled up by its left part.
        let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        start.press(forDuration: 0.01, thenDragTo: at(0.3, 0.2), withVelocity: 700, thenHoldForDuration: 0.1); pause(1)
        XCTAssert(isOpen, "pulled up"); close()
        picture("\(name) after")
    }

    func testUpright() throws { try everything(.portrait, "upright") }
    func testSideways() throws { try everything(.landscapeLeft, "sideways") }

    /// The timeline in the bar, played and paused, dragged and tapped.
    func testTimeline() throws {
        try begin(.portrait)
        let slider = app.descendants(matching: .any)["Position"].firstMatch
        func spot(_ x: Double) -> XCUICoordinate { slider.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)) }
        for paused in [false, true] {
            if paused { app.buttons["Pause"].firstMatch.tap(); pause(0.5) }
            print("RESULT paused \(paused), before", slider.value ?? "-")
            spot(0.1).press(forDuration: 0.1, thenDragTo: spot(0.5), withVelocity: 300, thenHoldForDuration: 0.1); pause(0.4); print("RESULT dragged to half", slider.value ?? "-")
            spot(0.3).tap(); pause(0.4); print("RESULT tapped at 0.3", slider.value ?? "-")
        }
        for (i, x) in [0.7, 0.2, 0.6].enumerated() {
            spot(0.1).press(forDuration: 0.1, thenDragTo: spot(x), withVelocity: 300, thenHoldForDuration: 0.1); pause(0.4); print("RESULT \(i) dragged to \(x):", slider.value ?? "-")
            pause(2.5); print("RESULT \(i) later:", slider.value ?? "-")
        }
        picture("timeline")
    }

    /// A song in the sidebar plays when it's pressed, and its album is there, also after taking it out again. Then the keys for the sidebar and the search.
    func testPinnedSong() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only on an iPad")
        XCUIDevice.shared.orientation = .landscapeLeft
        open("album:200"); pause(5); picture("album")
        let song = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Signal Fires'")).firstMatch
        XCTAssert(song.waitForExistence(timeout: 10))
        /// Presses it in the song's menu, if it's there.
        func choose(_ title: String) -> Bool {
            // The one in the album, not in the sidebar or the player.
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Signal Fires'")).allElementsBoundByIndex.max { $0.frame.width < $1.frame.width }
            row?.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 1); pause(1); picture("menu for \(title)")
            let item = app.buttons[title].firstMatch
            for _ in 0..<3 where !item.exists || !item.isHittable { app.swipeUp(velocity: .slow); pause(0.5) }
            guard item.exists, item.isHittable else { at(0.95, 0.95).tap(); pause(1); return false }
            item.tap(); pause(1.5); return true
        }
        // Left over from a run that broke off.
        if !choose("Pin to Sidebar") { XCTAssert(choose("Remove from Sidebar")); XCTAssert(choose("Pin to Sidebar"), "can be pinned") }
        picture("pinned")
        let entry = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Signal Fires'")).allElementsBoundByIndex.filter { $0.frame.width > 60 }.min { $0.frame.minX < $1.frame.minX }
        XCTAssertNotNil(entry, "in the sidebar"); entry?.tap(); pause(2.5); picture("pressed")
        XCTAssert(bar.label.contains("Signal Fires"), "it plays: \(bar.label)")
        XCTAssert(app.buttons["Shuffle"].firstMatch.exists, "its album is there")
        XCTAssert(choose("Remove from Sidebar"), "and taken out again"); picture("taken out"); XCTAssert(app.buttons["Shuffle"].firstMatch.exists, "still its album")
        app.typeKey("2", modifierFlags: .command); pause(1.5); picture("command 2")
        app.typeKey("f", modifierFlags: [.command, .shift]); pause(1.5); picture("shift command f"); XCTAssert(app.keyboards.firstMatch.exists, "the cursor is in the field")
        app.typeKey("1", modifierFlags: .command); pause(1.5); picture("command 1")
        app.typeKey("f", modifierFlags: [.command, .option]); pause(1.5); picture("option command f"); XCTAssert(isOpen, "the full player")
        app.typeKey("f", modifierFlags: .command); pause(1.5); picture("command f in the player"); XCTAssertFalse(isOpen, "the search instead")
    }

    /// From one direction to the other: the page and the song stay.
    func testTurning() throws {
        try begin(.landscapeLeft)
        app.descendants(matching: .any)["Albums"].firstMatch.tap(); pause(1.5); picture("albums sideways")
        XCUIDevice.shared.orientation = .portrait; pause(2); picture("albums upright")
        XCUIDevice.shared.orientation = .landscapeLeft; pause(2); picture("albums sideways again")
        XCUIDevice.shared.orientation = .portrait
    }

    /// Space and ⌘ shortcuts belong to the player, but not while something is being written.
    func testKeyboard() throws {
        try begin(.landscapeLeft)
        XCTAssert(app.buttons["Pause"].firstMatch.exists)
        app.typeKey(" ", modifierFlags: []); pause(0.8); XCTAssert(app.buttons["Play"].firstMatch.exists, "space pauses")
        app.typeKey("f", modifierFlags: .command); pause(1.5)
        let field = app.searchFields.firstMatch; XCTAssert(field.waitForExistence(timeout: 5), "⌘F opens the search")
        if !app.keyboards.firstMatch.exists { field.tap(); pause(0.5) }
        for key in ["n", "e", "o", "n", " ", "t"] { app.typeKey(key, modifierFlags: []) }
        pause(1.5); picture("typed"); print("RESULT typed", field.value ?? "-")
        XCTAssertEqual((field.value as? String)?.lowercased(), "neon t"); XCTAssert(app.buttons["Play"].firstMatch.exists, "and nothing plays because of it")
    }

    /// The largest letters, upright and sideways.
    func testLargeText() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only on an iPad")
        for (way, name) in [(UIDeviceOrientation.portrait, "upright"), (.landscapeLeft, "sideways")] {
            XCUIDevice.shared.orientation = way
            open("play", arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
            XCTAssert(bar.waitForExistence(timeout: 20)); pause(3); picture("\(name) home")
            bar.tap(); pause(1.2); picture("\(name) player"); XCTAssert(isOpen); close()
            app.buttons["Queue"].firstMatch.tap(); pause(1.2); picture("\(name) queue")
            open("album:101 play", arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]); pause(5); picture("\(name) album")
        }
        XCUIDevice.shared.orientation = .portrait
    }

    /// A window that's made narrow and wide again: the page stays, and the player is there in every size.
    func testSmallWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only on an iPad")
        XCUIDevice.shared.orientation = .landscapeLeft
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch(); pause(2)
        let entry = settings.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Multitasking'")).firstMatch
        for _ in 0..<4 where !entry.isHittable { settings.swipeUp(); pause(0.5) }
        entry.tap(); pause(1.5)
        let windows = settings.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Windowed Apps'")).firstMatch
        if windows.exists { windows.tap(); pause(1.5) }
        picture("settings"); settings.terminate()
        try begin(.landscapeLeft)
        func size(_ name: String) { let f = app.windows.firstMatch.frame; print("RESULT", name, f); picture(name) }
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func corner(to x: Double, _ y: Double) {
            let f = app.windows.firstMatch.frame, zero = screen.coordinate(withNormalizedOffset: .zero)
            zero.withOffset(CGVector(dx: f.maxX - 4, dy: f.maxY - 4)).press(forDuration: 0.2, thenDragTo: zero.withOffset(CGVector(dx: x, dy: y)), withVelocity: 500, thenHoldForDuration: 0.3); pause(2)
        }
        if app.windows.firstMatch.frame.width < 1000 { corner(to: 1300, 1000) } // however the last test left it
        app.descendants(matching: .any)["Albums"].firstMatch.tap(); pause(1.5); size("whole")
        corner(to: 420, 760); size("narrow"); XCTAssert(bar.exists, "the player is there")
        bar.tap(); pause(1.5); size("narrow player"); XCTAssert(isOpen); drag(from: (0.5, 0.15), to: (0.5, 0.8), speed: 1500); pause(1.2)
        corner(to: 780, 760); size("half"); corner(to: 700, 420); size("low"); corner(to: 1180, 800); size("wide again")
        XCTAssert(bar.exists, "still there")
        // Quickly to and fro, from Home and from a page of the sidebar.
        for round in 0..<3 { corner(to: 420, 760); corner(to: 1300, 950); print("RESULT round", round, app.windows.firstMatch.frame) }
        XCTAssert(app.descendants(matching: .any)["Artists"].firstMatch.waitForExistence(timeout: 3), "the sidebar is back"); size("in the end")
    }
}
