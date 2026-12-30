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

    /// Home scrolled up under its title, into an album and back: for looking at the film, how the top fades on the way.
    func testTopEdge() {
        open("play", arguments: ["-look", "dark"]); XCTAssert(gear.waitForExistence(timeout: 20)); pause(3)
        drag(from: (0.5, 0.7), to: (0.5, 0.45), speed: 700); pause(1.5); picture("home, scrolled")
        for i in 0..<2 {
            at(0.3, 0.42).tap(); pause(1.6)
            if i == 0 { drag(from: (0.5, 0.7), to: (0.5, 0.35), speed: 700); pause(1); picture("album, scrolled"); drag(from: (0.5, 0.35), to: (0.5, 0.8), speed: 1500); pause(1) }
            NSLog("RESULT film")
            drag(from: (0.01, 0.5), to: (0.8, 0.5), speed: i == 0 ? 500 : 1500); pause(1.6)
        }
        picture("home, back again")
        app.buttons["Library"].firstMatch.tap(); pause(1.5); app.staticTexts["Albums"].firstMatch.tap(); pause(2)
        drag(from: (0.5, 0.7), to: (0.5, 0.45), speed: 700); pause(1.2); picture("albums, scrolled")
    }

    /// Back to Search: for looking at the film, how the field and its glass come back.
    func testSearchBack() {
        for look in ["dark", "light"] {
            open("play", arguments: ["-look", look]); XCTAssert(gear.waitForExistence(timeout: 20)); pause(2)
            app.buttons["Search"].firstMatch.tap(); pause(2.5); picture("search, \(look)")
            for i in 0..<3 {
                at(0.3, 0.42).tap(); pause(1.6)
                if i == 0 { picture("further in, \(look)") }
                NSLog("RESULT film")
                drag(from: (0.01, 0.5), to: (0.8, 0.5), speed: i == 0 ? 500 : 1500); pause(1.6)
            }
            app.buttons["Library"].firstMatch.tap(); pause(1); app.staticTexts["Playlists"].firstMatch.tap(); pause(1.5); picture("playlists, \(look)")
            drag(from: (0.01, 0.5), to: (0.8, 0.5), speed: 1500); pause(1.2)
        }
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

    /// Several things in a row, wherever the later ones land: one album opens, and nothing on its page is pressed while it's still growing or leaving.
    func testQuickTaps() {
        begin()
        let first = (0.22, 0.45)
        func look(_ name: String) {
            pause(1.4)
            print("RESULT \(name): in an album \(inAlbum), home \(isHome)")
            for _ in 0..<4 where !isHome { swipeBack(); pause(1) }
            if !isHome { picture(name); print("RESULT stuck, started again"); open("play"); pause(4) }
        }
        for spot in [first, (0.6, 0.45), (0.5, 0.47), (0.35, 0.585), (0.4, 0.72), (0.4, 0.78)] {
            for wait in [0.12, 0.4] {
                touches([Touch(at: 0, from: first), Touch(at: wait, from: spot)]); look("tap \(spot) after \(wait)")
            }
        }
        // Out of an album that has long been there, then at once something else.
        for (i, wait) in [0.3, 0.8].enumerated() {
            for spot in [(0.6, 0.45), (0.5, 0.47), (0.35, 0.585), (0.4, 0.72)] {
                cover.tap(); pause(1.4)
                touches([Touch(at: 0, from: (0.01, 0.5), to: (0.8, 0.5), seconds: 0.25), Touch(at: wait, from: spot)]); look("out, tap \(spot) \(i)")
            }
        }
        // In, back, and the next one, all within a second or so.
        for (back, next) in [(0.3, 0.55), (0.8, 1.05)] {
            for spot in [first, (0.6, 0.45), (0.5, 0.47), (0.4, 0.72)] {
                touches([Touch(at: 0, from: first), Touch(at: back, from: (0.01, 0.5), to: (0.8, 0.5), seconds: 0.25), Touch(at: next, from: spot)]); look("back at \(back), tap \(spot) at \(next)")
            }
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
