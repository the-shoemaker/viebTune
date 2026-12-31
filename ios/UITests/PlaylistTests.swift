import XCTest

/// Folders, smart playlists, moving songs right on the page, and everything beside it. Needs a fresh mock-plex.py (GET /test/reset).
final class PlaylistTests: AppTest {
    private func anything(_ text: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
    private func see(_ element: XCUIElement, _ what: String, _ time: Double = 10) { XCTAssert(element.waitForExistence(timeout: time), what) }
    private func ask(_ what: String) -> String { (try? String(contentsOf: URL(string: "http://127.0.0.1:32499/test/" + what)!, encoding: .utf8)) ?? "?" }
    private func reset() { _ = ask("reset") }

    func testPictures() {
        reset()
        open("foldered playlists"); see(anything("Trips"), "the folder"); pause(1.5); picture("playlists")
        anything("Trips").tap(); pause(1.2); picture("folder")
        open("nofolders playlist:801"); see(anything("Original Order"), "the playlist"); pause(1.5); picture("playlist")
        for _ in 0..<4 { drag(from: (0.5, 0.75), to: (0.5, 0.2)); pause(0.5) }
        see(anything("Suggestions"), "suggestions"); pause(2); picture("suggestions")
        open("smart"); see(app.staticTexts["New Smart Playlist"], "the editor", 25); pause(2); picture("smart")
        drag(from: (0.5, 0.8), to: (0.5, 0.2)); pause(1); picture("smart-below")
    }
    func testSheets() {
        reset()
        for (name, list) in [("edit", "801"), ("merge", "801"), ("doubles", "802"), ("smooth", "801")] { open("sheet:\(name):\(list)"); pause(name == "smooth" ? 9 : 5); picture(name) }
    }
    func testMakingSmart() {
        reset()
        open("smart"); see(app.staticTexts["New Smart Playlist"], "the editor", 25); pause(1)
        app.buttons["Create"].firstMatch.tap()
        see(anything("Edit Rules"), "its page opens"); pause(1); picture("made")
        XCTAssert(ask("log").contains("created smart Songs with an E"), ask("log"))
        anything("Edit Rules").tap()
        see(app.staticTexts["Edit Smart Playlist"], "its rules open again"); pause(2); picture("rules")
    }
    /// Held and dragged to another place, right on the page.
    func testMovingInPlace() {
        reset()
        open("playlist:801"); see(anything("Original Order"), "the playlist"); pause(1.5)
        let before = ask("playlist?title=Running").split(separator: "\n").map(String.init)
        let songs = before.prefix(6).map { String($0.drop { $0 != " " }.dropFirst()) }
        print("RESULT before", songs)
        // Clear of the player.
        drag(from: (0.5, 0.7), to: (0.5, 0.35), speed: 500, hold: 0.3); pause(1)
        let first = anything(songs[0]), fourth = anything(songs[3])
        see(first, "the first song"); see(fourth, "the fourth")
        let a = first.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)), b = fourth.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.85))
        // Any longer and the menu is open: then the finger is on that.
        a.press(forDuration: 0.55, thenDragTo: b, withVelocity: 300, thenHoldForDuration: 0.6)
        pause(2); picture("moved")
        let after = ask("playlist?title=Running").split(separator: "\n").map { String($0.drop { $0 != " " }.dropFirst()) }
        print("RESULT after", after.prefix(6), "log", ask("log"))
        XCTAssertEqual(Array(after.prefix(5)), [songs[1], songs[2], songs[3], songs[0], songs[4]])
    }
    func testMovingAlbums() {
        reset()
        open("collection", arguments: ["-sort.collection", "own||0"]); pause(3); picture("collection")
        // The first cover to behind the second.
        at(0.27, 0.73).press(forDuration: 0.8, thenDragTo: at(0.85, 0.73), withVelocity: 300, thenHoldForDuration: 0.6)
        pause(2); picture("moved")
        print("RESULT log", ask("log"))
        XCTAssert(ask("log").contains("moved in collection"), ask("log"))
    }
}
