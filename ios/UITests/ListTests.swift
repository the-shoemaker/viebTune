import XCTest

/// Playlists and ratings from the first tap to the server and back. Needs a fresh mock-plex.py (GET /test/reset).
final class ListTests: AppTest {
    private func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }
    private func anything(_ text: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
    private func see(_ element: XCUIElement, _ what: String, _ time: Double = 8) { XCTAssert(element.waitForExistence(timeout: time), what) }
    /// Another start of the app, with nothing of the last one but what was saved.
    private func reset() {
        let done = expectation(description: "reset")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:32499/test/reset")!) { _, _, _ in done.fulfill() }.resume()
        wait(for: [done], timeout: 5)
    }

    func testPlaylist() {
        reset(); open("library"); pause(3)
        anything("Playlists").tap(); pause(1.5)
        picture("playlists")
        button("New Playlist").tap(); pause(1)
        picture("new playlist")
        let name = app.alerts.textFields.firstMatch
        see(name, "asks for a name"); name.typeText("Night Drive"); pause(1.5)
        picture("name typed")
        app.alerts.buttons["Create"].tap(); pause(2)
        picture("after creating")
        // An empty one says what to do.
        if !anything("No Songs Yet").exists { anything("Night Drive").tap() }
        see(anything("No Songs Yet"), "an empty playlist says so")
        picture("empty playlist")
        button("Add Songs").tap(); pause(2)
        picture("song picker")
        app.swipeUp(velocity: .slow); pause(0.8)
        picture("song picker, scrolled")
        app.swipeDown(velocity: .slow); pause(0.8)
        let search = app.searchFields.firstMatch
        search.tap(); search.typeText("lanterns"); pause(1.5)
        picture("song picker, searching")
        app.staticTexts["Lanterns Out (WMA)"].firstMatch.tap(); pause(0.4)
        picture("song picker, one chosen")
        app.staticTexts["Lanterns Out (E-AC3)"].firstMatch.tap(); pause(0.4)
        picture("song picker, two chosen")
        button("Add").tap(); pause(2)
        picture("playlist with songs")
        see(anything("2 songs"), "both are in it")
        // Editing: another name, one song less.
        button("Edit").tap(); pause(1.5)
        picture("editor")
        let field = app.textFields.firstMatch
        field.tap(); field.typeText(" 2"); pause(0.5)
        button("Cancel").tap(); pause(1)
        picture("discard?")
        see(button("Discard"), "asks before throwing changes away")
        button("Discard").tap(); pause(1.5)
        XCTAssert(anything("Night Drive").exists)
        // Everything is still there after a new start.
        open("library"); pause(3); anything("Playlists").tap(); pause(1.5)
        see(anything("Night Drive"), "kept by the server")
        anything("Night Drive").press(forDuration: 1); pause(1)
        picture("playlist menu")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete Playlist'")).firstMatch.tap(); pause(1)
        picture("delete?")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete'")).allElementsBoundByIndex.last?.tap(); pause(2)
        picture("deleted")
        // Not the message that says it's deleted.
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Night Drive'")).firstMatch.exists, "gone")
    }

    /// What's New, from the bell: the list fades behind the button, and the button leads to the requests.
    func testWhatsNew() {
        for look in ["dark", "light"] {
            reset(); open("bellopen", more: ["VIEBTUNE_LIDARR": "http://127.0.0.1:32495 demo"], arguments: ["-look", look])
            see(button("All Requests"), "the way to the requests", 15); pause(1.5)
            picture("half, \(look)")
            drag(from: (0.5, 0.75), to: (0.5, 0.2)); pause(1.2)
            picture("scrolled, \(look)")
            drag(from: (0.5, 0.6), to: (0.5, 0.1)); pause(1.2)
            picture("at the end, \(look)")
        }
        button("All Requests").tap(); pause(2)
        picture("requests")
        XCTAssertFalse(button("All Requests").exists, "the sheet is gone")
    }

    /// The dialog for a new playlist answers the first tap.
    func testDialog() {
        reset(); open("library"); pause(3); anything("Playlists").tap(); pause(1.5)
        for round in 1...4 {
            button("New Playlist").tap(); pause(1)
            let name = app.alerts.textFields.firstMatch
            see(name, "asks for a name"); name.typeText("Round \(round)"); pause(round < 3 ? 0.3 : 1.5)
            app.alerts.buttons["Create"].tap(); pause(1.5)
            XCTAssertFalse(app.alerts.firstMatch.exists, "round \(round): the first tap is heard")
            app.navigationBars.buttons.element(boundBy: 0).tap(); pause(1)
        }
    }

    /// From a song's menu into a playlist.
    func testAddFromMenu() {
        reset(); open("album:2a97516c~200"); pause(4)
        picture("album")
        button("More").firstMatch.exists ? button("More").tap() : app.buttons.matching(NSPredicate(format: "label CONTAINS 'More'")).element(boundBy: 1).tap()
        pause(1); picture("album menu")
        app.buttons["Add to Playlist"].firstMatch.tap(); pause(1)
        picture("playlist chooser")
        // The second time, viebTune says that it's in there already.
        app.buttons["Running"].firstMatch.tap(); pause(1.5); picture("added")
        pause(4)
        button("More").firstMatch.exists ? button("More").tap() : app.buttons.matching(NSPredicate(format: "label CONTAINS 'More'")).element(boundBy: 1).tap()
        pause(1); app.buttons["Add to Playlist"].firstMatch.tap(); pause(1.5); picture("already in it")
        app.buttons["Running"].firstMatch.tap(); pause(1.2); picture("nothing twice")
    }

    func testRatings() {
        reset(); open("album:200", arguments: ["-showsRatings", "<true/>"]); pause(4)
        picture("album with ratings")
        open("rated", arguments: ["-showsRatings", "<true/>"]); pause(4); picture("rated page")
        open("albums", arguments: ["-showsRatings", "<true/>"]); pause(4); picture("albums with ratings")
        see(button("Filter"), "can be narrowed down")
        button("Filter").tap(); pause(1); picture("filter")
        open("library", arguments: ["-showsRatings", "<true/>"]); pause(3); picture("library with ratings")
    }

    /// Filters on the albums: the half sheet, the whole one, chips on the page, and away again.
    func testFilters() {
        reset(); open("albums"); pause(4); picture("albums")
        button("Filter").tap(); pause(1.5); picture("half")
        XCTAssert(app.buttons["Not Rated"].firstMatch.waitForExistence(timeout: 5), "there is something to choose")
        drag(from: (0.5, 0.6), to: (0.5, 0.15)); pause(1.2); picture("whole")
        app.buttons["Live"].firstMatch.tap(); pause(1); picture("chosen")
        drag(from: (0.5, 0.08), to: (0.5, 0.95), speed: 2500); pause(1.2)
        if app.buttons["Not Rated"].firstMatch.exists { drag(from: (0.5, 0.55), to: (0.5, 0.98), speed: 2500); pause(1.2) }
        picture("chips")
        open("playlist:800"); pause(4); picture("playlist")
        button("Filter").tap(); pause(1.5); picture("playlist, filter")
    }

    /// Switched off, nothing on any page speaks of them.
    func testNoRatings() {
        reset()
        for page in ["home", "library", "albums", "artists", "album:200", "artist:100", "play player", "playlist:800", "settings:pages"] {
            open(page, arguments: ["-showsRatings", "<false/>"]); pause(4)
            let found = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] ' star' OR label CONTAINS[c] 'rated' OR label CONTAINS[c] 'rating' OR label CONTAINS[c] 'favorite'")).allElementsBoundByIndex.map(\.label)
            print("RESULT \(page):", found.isEmpty ? "nothing" : found.joined(separator: " | "))
            picture("no ratings, \(page)")
            if !page.hasPrefix("settings") { XCTAssert(found.isEmpty, "\(page) says nothing about ratings") }
        }
    }

    func testOffline() {
        reset(); open("offline album:200"); pause(5); picture("offline album")
        open("offline library"); pause(4); picture("offline library")
        open("offline downloaded"); pause(4); picture("nothing downloaded")
    }
}
