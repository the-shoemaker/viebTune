import XCTest

/// Everything into one file and back again. Needs a fresh mock-plex.py (GET /test/reset).
final class TransferTests: AppTest {
    private func anything(_ text: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
    private func see(_ text: String, _ time: Double = 15) { XCTAssert(anything(text).waitForExistence(timeout: time), text) }
    private func reset() { _ = try? String(contentsOf: URL(string: "http://127.0.0.1:32499/test/reset")!, encoding: .utf8) }

    func testExport() {
        reset()
        open("transfer:one"); see("M3U Playlist"); pause(1); picture("one")
        open("transfer:export"); see("With Small Covers"); pause(1); picture("export")
        app.buttons["Export"].firstMatch.tap(); see("Save or Send"); pause(1); picture("made")
        anything("Save or Send").tap(); pause(3); picture("share")
    }
    func testImport() {
        reset()
        open("transfer:import"); see("Choose a file"); pause(1); picture("import")
        open("transfer:ready"); see("songs are in your library", 40); pause(1); picture("ready")
        drag(from: (0.5, 0.8), to: (0.5, 0.2)); pause(1); picture("ready-below")
        app.buttons["Import"].firstMatch.tap(); see("The import is done"); pause(1); picture("done")
        app.buttons["Show Missing Songs"].tap(); see("Copy List"); pause(2); picture("missing")
        open("settings:transfer"); see("Export Library"); pause(1); picture("settings")
        reset()
    }
    /// Its window is closed while it works: a message leads to the list.
    func testNotice() {
        reset()
        open("transfer:notice"); see("The import is done", 40); pause(0.6); picture("notice")
        app.buttons["Show"].tap(); see("Copy List"); pause(2); picture("missing")
        reset()
    }
}
