import XCTest

/// Into an album from Home and back again: the buttons at the top and the covers have to be there at once.
final class BackTests: AppTest {
    private var gear: XCUIElement { app.buttons["Settings"].firstMatch }
    private var back: XCUIElement { app.navigationBars.buttons.firstMatch }
    /// A cover on Home, well inside the screen.
    private var cover: XCUICoordinate { at(0.22, 0.45) }
    /// In an album the magnifying glass lies where the gear was.
    private var isHome: Bool { gear.exists && gear.isHittable }
    private var inAlbum: Bool { app.buttons["Shuffle"].firstMatch.exists }

    private func begin(_ server: String = "http://127.0.0.1:32499") {
        open("play", server: server)
        XCTAssert(gear.waitForExistence(timeout: 20), "Home with the gear")
        pause(3); picture("home")
        Impatience.isOn = true
    }
    override func tearDown() async throws { Impatience.isOn = false }

    private func swipeBack() { drag(from: (0.01, 0.5), to: (0.8, 0.5), speed: 1500) }
    private func waited(_ limit: Double = 5, for condition: () -> Bool) -> Double {
        let start = Date()
        while !condition(), Date().timeIntervalSince(start) < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        return Date().timeIntervalSince(start)
    }

    func testSwipeBack() {
        begin()
        var late: [String] = []
        for i in 1...14 {
            cover.tap()
            XCTAssertLessThan(waited { inAlbum }, 5, "the album opens (\(i))"); pause(i % 3 == 0 ? 0.2 : 1)
            if i == 1 { picture("album") }
            swipeBack()
            let time = waited(3) { isHome }
            print("RESULT gear back after \(String(format: "%.2f", time)) s, round \(i)")
            if time > 1.5 {
                picture("late, round \(i)"); late.append("round \(i): in the album \(inAlbum), gear exists \(gear.exists)")
                print("RESULT late", late.last!)
                if !isHome { swipeBack(); pause(2); print("RESULT after another swipe: home \(isHome)") }
            }
            // The next one at once, without waiting for anything.
        }
        XCTAssertEqual(late, [], "the gear is back right away")
        pause(1.5); picture("home again")
        XCTAssert(isHome)
    }

    /// Pressing a cover the moment the swipe has ended has to open it.
    func testTapsRightAfter() {
        begin()
        for i in 1...4 {
            cover.tap(); _ = waited { inAlbum }; pause(1)
            swipeBack(); cover.tap(); pause(1.6)
            print("RESULT pressed right after swiping back, round \(i):", inAlbum ? "opened" : "NOTHING OPENED")
            XCTAssert(inAlbum, "opens right after swiping back")
            swipeBack(); pause(1.2)
            XCTAssert(isHome, "and back")
        }
    }

    /// The gear pressed right after swiping back, where it's seen: Settings has to open every time.
    func testGearRightAfter() {
        var missed: [Int] = []
        for launch in 0..<2 {
            begin()
            for i in 1...5 {
                cover.tap(); _ = waited { inAlbum }; pause(1)
                swipeBack(); pause(0.15)
                at(0.895, 0.085).tap()
                let time = waited(3) { app.buttons["Done"].firstMatch.exists || app.staticTexts["Playback"].firstMatch.exists }
                let hittable = gear.exists && gear.isHittable
                print("RESULT gear pressed, round \(launch).\(i): settings after \(String(format: "%.2f", time)) s, gear hittable \(hittable)")
                if time >= 3 { missed.append(launch * 10 + i); picture("missed \(launch).\(i)"); continue }
                if i == 1 { picture("settings") }
                drag(from: (0.5, 0.12), to: (0.5, 0.95), speed: 2500); pause(1)
            }
            Impatience.isOn = false
        }
        XCTAssertEqual(missed, [], "Settings opens")
    }

    /// Back again before the album has quite arrived, as one does looking for something.
    func testQuickBack() {
        begin()
        for wait in [0.05, 0.2, 0.35, 0.5, 0.7, 0.9, 1.2] {
            for _ in 0..<2 {
                NSLog("BACK 0 waits \(wait)")
                cover.tap(); pause(wait); swipeBack(); pause(0.35)
                let time = waited(4) { isHome }
                print("RESULT back \(wait) s after opening: gear after \(String(format: "%.2f", 0.35 + time)) s, in the album \(inAlbum)")
                pause(1.5)
                if !isHome { swipeBack(); pause(2.5) }
            }
        }
    }

    /// Let go half way: the page stays, and so does everything about it.
    func testChangedMind() {
        begin()
        cover.tap(); _ = waited { inAlbum }; pause(1)
        drag(from: (0.01, 0.5), to: (0.25, 0.5), speed: 200, hold: 0.5); pause(1.2); picture("changed mind")
        XCTAssert(inAlbum && !isHome, "still in the album")
        back.tap()
        let time = waited { isHome }
        print("RESULT gear after the back button: \(String(format: "%.2f", time)) s")
        XCTAssertLessThan(time, 1.5)
        pause(1); picture("home after button")
    }

    /// Every way out of an album, each followed at once by pressing the next cover. What took how long is in the app's log.
    func testEveryWay() { everyWay("http://127.0.0.1:32499") }
    /// The same with thousands of albums: mock-plex.py --port 32497 --big 4000.
    func testEveryWayBig() { everyWay("http://127.0.0.1:32497") }
    private func everyWay(_ server: String) {
        let ways: [(String, () -> Void)] = [
            ("edge, fast", { self.swipeBack() }),
            ("edge, slow and let go half way", { self.drag(from: (0.01, 0.5), to: (0.65, 0.5), speed: 500) }),
            ("middle, fast", { self.drag(from: (0.3, 0.75), to: (0.95, 0.75), speed: 1500) }),
            ("pulled down", { self.drag(from: (0.5, 0.2), to: (0.5, 0.8), speed: 1200) }),
            ("button", { self.back.tap() }),
        ]
        begin(server)
        for (name, leave) in ways {
            for i in 1...3 {
                NSLog("BACK")
                cover.tap(); _ = waited { inAlbum }; pause(1.2)
                leave(); let gone = Date()
                cover.tap()
                let opened = waited(6) { inAlbum && !isHome }
                print("RESULT way \(name), \(i): pressed \(String(format: "%.2f", Date().timeIntervalSince(gone) - opened)) s later, open after \(String(format: "%.2f", opened)) s")
                pause(1); swipeBack(); pause(2)
                if !isHome { picture("stuck, \(name) \(i)"); print("RESULT stuck"); open("play", server: server); pause(4) }
            }
        }
    }

    /// In and out, for measuring what the app does meanwhile.
    func testInAndOutBig() {
        begin("http://127.0.0.1:32497")
        for _ in 1...10 { cover.tap(); _ = waited { inAlbum }; pause(0.8); swipeBack(); pause(1.2) }
    }
}
