import XCTest

/// The settings on iPhone: every page, what opens from them, the search and the welcome, in English and German.
final class SettingsTests: AppTest {
    private static let german = ["-AppleLanguages", "(de)", "-AppleLocale", "de_CH"]
    private static let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
    private func anything(_ text: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
    private func row(_ title: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).allElementsBoundByIndex.last ?? app.buttons[title] }
    private func back() { app.navigationBars.buttons.element(boundBy: 0).tap(); pause(1) }
    private func reach(_ title: String) {
        for _ in 0..<8 where !(row(title).exists && row(title).isHittable) { drag(from: (0.5, 0.7), to: (0.5, 0.4)); pause(0.6) }
        XCTAssert(row(title).exists && row(title).isHittable, "\(title) is there")
    }

    private func settings(_ word: String, _ arguments: [String]) {
        open("", arguments: arguments)
        let gear = app.buttons[word].firstMatch
        XCTAssert(gear.waitForExistence(timeout: 20)); pause(2)
        gear.tap(); pause(1.5); picture("settings")
    }

    private func pages(_ titles: [String], about: [String], more: Bool = false) {
        for title in titles {
            reach(title); row(title).tap(); pause(1.2); picture(title)
            if title == titles.last {
                for page in about { reach(page); row(page).tap(); pause(1.2); picture(page); back() }
            } else if more { drag(from: (0.5, 0.8), to: (0.5, 0.2)); pause(0.8); picture(title + " further down") }
            back()
        }
    }
    private let english = ["General", "Servers", "Requests", "Playback", "Equalizer", "Quality", "Downloads", "Appearance", "Pages", "Lyrics", "Karaoke", "About"]
    private let deutsch = ["Allgemein", "Server", "Anfragen", "Wiedergabe", "Equalizer", "Qualität", "Downloads", "Erscheinungsbild", "Seiten", "Songtexte", "Karaoke", "Über"]

    func testPages() { settings("Settings", ["-look", "light"]); pages(english, about: ["Privacy", "Acknowledgements", "All Release Notes"]) }
    /// What's the same on all devices.
    func testSync() {
        settings("Settings", ["-look", "dark", "-syncsSettings", "YES"]); reach("Servers"); row("Servers").tap(); pause(1.2)
        for part in 1...3 { picture("servers \(part)"); drag(from: (0.5, 0.8), to: (0.5, 0.25)); pause(0.8) }
    }
    func testGerman() { settings("Einstellungen", Self.german + ["-look", "dark"]); pages(deutsch, about: ["Datenschutz", "Mitwirkende", "Alle Versionen"], more: true) }
    func testLargeText() { settings("Einstellungen", Self.german + Self.large + ["-look", "light"]); pages(deutsch, about: [], more: true) }

    /// The app itself in German: every tab, an album, the player and the queue.
    func testGermanApp() {
        open("", arguments: Self.german + ["-look", "light"])
        XCTAssert(app.buttons["Einstellungen"].firstMatch.waitForExistence(timeout: 20)); pause(2); picture("Start")
        for tab in ["Mediathek", "Suchen", "Start"] { app.tabBars.buttons[tab].firstMatch.tap(); pause(1.5); picture(tab + " tab") }
        at(0.25, 0.42).tap(); pause(2); picture("album")
        at(0.4, 0.75).tap(); pause(2.5)
        let small = app.descendants(matching: .any)["small player"].firstMatch
        XCTAssert(small.waitForExistence(timeout: 5)); small.tap(); pause(2); picture("player")
        app.buttons["Warteschlange"].firstMatch.tap(); pause(1.5); picture("queue")
        app.buttons["Mehr"].firstMatch.tap(); pause(1.2); picture("menu")
    }

    func testWelcome() {
        settings("Settings", ["-look", "light"])
        reach("General"); row("General").tap(); pause(1)
        reach("Show Welcome Again"); row("Show Welcome Again").tap(); pause(2); picture("welcome")
        XCTAssert(anything("Welcome to viebTune").exists)
        app.buttons["Get Started"].firstMatch.tap(); pause(1.5); picture("after the welcome")
        XCTAssertFalse(anything("Welcome to viebTune").exists)
    }

    /// The search fields follow when light turns to dark while the app is open, and the app's own look counts for more than the phone's.
    func testSearchField() {
        for (look, phone) in [("system", XCUIDevice.Appearance.light), ("dark", .light), ("light", .dark)] {
            XCUIDevice.shared.appearance = phone
            open("", arguments: ["-look", look])
            XCTAssert(app.tabBars.buttons["Search"].firstMatch.waitForExistence(timeout: 20)); pause(2)
            app.tabBars.buttons["Search"].firstMatch.tap(); pause(1.5); picture("\(look) search")
            if look == "system" { XCUIDevice.shared.appearance = .dark; pause(2); picture("switched search") }
            app.tabBars.buttons["Home"].firstMatch.tap(); pause(1)
            if look == "system" { XCUIDevice.shared.appearance = .light; pause(1.5) }
            app.buttons["Settings"].firstMatch.tap(); pause(1.5); picture("\(look) settings")
            if look == "system" { XCUIDevice.shared.appearance = .dark; pause(2); picture("switched settings") }
        }
        XCUIDevice.shared.appearance = .light
    }

    /// From a search result to a row far down its page. In the film: the page comes in already there, and lights up once it stands.
    func testSearchWay() {
        settings("Settings", [])
        for (word, title) in [("clear now", "Clear Now"), ("top songs on artist", "Top Songs on Artist Pages"), ("add shelf", "Add Shelf")] {
            let field = app.searchFields.firstMatch
            field.tap(); field.typeText(word); pause(1.5)
            let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            guard hit.waitForExistence(timeout: 3) else { picture("no " + title); XCTFail("\(title) is found"); return }
            hit.tap(); pause(1.6); picture(title); pause(2)
            guard title != "Add Shelf" else { break }
            back(); if app.buttons["Clear text"].firstMatch.exists { app.buttons["Clear text"].firstMatch.tap() }
        }
    }

    /// Shelves on Home: found by the search, sorted by dragging inside a page that scrolls.
    func testSorting() {
        settings("Settings", [])
        let field = app.searchFields.firstMatch
        field.tap(); field.typeText("add shelf"); pause(1); picture("search")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add Shelf'")).firstMatch.tap(); pause(3); picture("home editor")
        drag(from: (0.9, 0.3), to: (0.9, 0.62), speed: 250, hold: 0.8); pause(1); picture("after dragging at the edge")
        at(0.4, 0.3).press(forDuration: 0.6, thenDragTo: at(0.4, 0.62), withVelocity: 250, thenHoldForDuration: 0.8); pause(1); picture("after holding and dragging")
    }
}
